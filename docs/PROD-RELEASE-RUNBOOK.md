# GraspCore production release runbook

Who runs it: CloudVests (AWS access, VPN, pipeline approval). GraspCore does
only the last phase (DNS), using `PROD-DNS-HANDOFF-GRASPCORE.md`.

Production data is a copy of the **current dev database**. Nothing is read from
the old production server.

| | Dev | Prod |
|---|---|---|
| Account / profile | 214041897411 / `graspcore-dev` | 520569937554 / `graspcore-prod` |
| ECS cluster | `ecs-graspcore-dev` | `ecs-graspcore-prod` |
| RDS instance | `rds-graspcore-dev` | `rds-graspcore-prod` |
| Media bucket | `s3-media-graspcore-dev-214041897411` | `s3-media-graspcore-prod-520569937554` |
| APP_KEY secret | `secret-app-key-graspcore-dev` | `secret-app-key-graspcore-prod` |
| ALB | `alb-graspcore-dev-573651962.eu-central-1.elb.amazonaws.com` | `alb-graspcore-prod-985659308.eu-central-1.elb.amazonaws.com` |
| CloudFront (media) | `d38doe7kap6m67.cloudfront.net` | `d1fr9q5qp3qxae.cloudfront.net` |

Rules for the whole runbook:
- Never print, paste or commit the APP_KEY, DB passwords or the dump file.
- The dump holds customer data. Keep it on an encrypted disk, outside any git
  repository, and delete it at the end (phase 1, step 8).
- Stop and ask if a check fails. Do not continue past a failed check.

---

## Phase 0: Prerequisites (confirm each one)

| # | Check | How |
|---|---|---|
| 0.1 | Dev is signed off (smoke test passed, test email received) | GraspCore and CloudVests |
| 0.2 | Prod IaC has no pending changes | `cd envs/prod && tofu plan` shows "No changes" |
| 0.3 | The data in dev is the data to launch with. Nobody is changing dev data from here on. | Tell the dev testers to stop |
| 0.4 | The old site holds no live data that must be kept | Confirm with GraspCore. The apex and www currently serve a marketing site. Anything created in the old system after the dev copy is **not** carried over. |
| 0.5 | `development` is merged into `main` | Pull request `development` to `main` in BabPlusCo/grac. `main` was 53 commits behind. |
| 0.6 | Prod SES: domain verified, DKIM signing on, production access, configuration set `graspcore-prod` is the identity default | Already verified |

## Phase 1: Database and APP_KEY (data from dev)

### 0. Look up the connection details (nothing is written down in this runbook)
Endpoints, the database user and the password are never stored in this
document. Look them up when you need them. Run this block once per terminal,
and again after switching VPN:

```bash
# pick the environment for this terminal: dev or prod
ENV=dev
P="--profile graspcore-$ENV --region eu-central-1"

DB_HOST=$(aws rds describe-db-instances $P --db-instance-identifier rds-graspcore-$ENV \
  --query 'DBInstances[0].Endpoint.Address' --output text)
DB_USER=$(aws rds describe-db-instances $P --db-instance-identifier rds-graspcore-$ENV \
  --query 'DBInstances[0].MasterUsername' --output text)
DB_SECRET=$(aws secretsmanager list-secrets $P \
  --query 'SecretList[?contains(Name,`db-master-password`)].Name | [0]' --output text)

# the password is read straight into a variable and never printed
read -rs DBPASS < <(aws secretsmanager get-secret-value $P --secret-id "$DB_SECRET" \
  --query SecretString --output text); echo
```
Use `ENV=prod` in the terminal that is connected to the prod VPN. Always run
`unset DBPASS` when finished. The commands below use `$DB_HOST`, `$DB_USER`
and `$DBPASS`.

### 1. Copy the APP_KEY from dev to prod
Dev holds the old production key, and the dump contains columns encrypted with
it. Prod must use the **same** key. Without it, AI settings, Google
connections and customer phone numbers cannot be read.

```bash
KEY=$(aws secretsmanager get-secret-value --profile graspcore-dev --region eu-central-1 \
  --secret-id secret-app-key-graspcore-dev --query SecretString --output text)
aws secretsmanager put-secret-value --profile graspcore-prod --region eu-central-1 \
  --secret-id secret-app-key-graspcore-prod --secret-string "$KEY" >/dev/null
unset KEY
```

Compare the two without showing either (the two hashes must match):

```bash
for e in dev prod; do
  aws secretsmanager get-secret-value --profile graspcore-$e --region eu-central-1 \
    --secret-id secret-app-key-graspcore-$e --query SecretString --output text | sha256sum | cut -c1-12
done
```

Only the first 12 characters are printed. Terraform will not overwrite the
secret (`ignore_changes` on its value).

### 2. Snapshot the prod database (safety net)
```bash
aws rds create-db-snapshot --profile graspcore-prod --region eu-central-1 \
  --db-instance-identifier rds-graspcore-prod --db-snapshot-identifier prod-before-data-load
aws rds wait db-snapshot-available --profile graspcore-prod --region eu-central-1 \
  --db-snapshot-identifier prod-before-data-load
```

### 3. Dump the dev database (connect to the dev VPN)
```bash
umask 077
MYSQL_PWD="$DBPASS" mysqldump -h $DB_HOST -u "$DB_USER" --ssl-mode=REQUIRED \
  --single-transaction --quick --routines --triggers --events \
  --default-character-set=utf8mb4 --databases grac --add-drop-database \
  > ~/secure/grac-dev-dump.sql
```
- Use a folder outside the repositories, for example `~/secure/`.
- If your client is MySQL 8, add `--column-statistics=0 --no-tablespaces`.
  (The warning "column statistics not supported by the server" is harmless.)
- **If the dump stalls** (the file stops growing for more than a minute while the
  server shows the connection idle), the VPN tunnel MTU is too large. Stop
  the dump, delete the partial file, and lower the MTU on the tunnel that holds
  your VPN address, then retry:
  `DEVIF=$(ip -o addr show | grep <your VPN IP> | awk '{print $2}'); sudo ip link set dev $DEVIF mtu 1300`
  (it resets when the VPN reconnects). Do the same before the restore if it
  stalls. A complete dump ends with `-- Dump completed`: check with
  `grep -a "^-- Dump completed" ~/secure/grac-dev-dump.sql`.
- `--add-drop-database` makes the restore **replace** the existing prod
  `grac` database. That is intended: it removes the earlier test data.

Record the dev row counts while dev is idle:
```bash
for t in $(MYSQL_PWD="$DBPASS" mysql -h $DB_HOST -u "$DB_USER" --ssl-mode=REQUIRED -N \
  -e "select table_name from information_schema.tables where table_schema='grac' order by 1"); do
  echo "$t $(MYSQL_PWD="$DBPASS" mysql -h $DB_HOST -u "$DB_USER" --ssl-mode=REQUIRED -N -e "select count(*) from grac.\`$t\`")"
done > ~/secure/counts-dev.txt
unset DBPASS
```
Then disconnect the dev VPN.

### 4. Check the dump for dev-only values (counts only, no data shown)
```bash
for s in dev.graspcore.com media.dev.graspcore.com localhost; do
  echo "$s: $(grep -c "$s" ~/secure/grac-dev-dump.sql)"
done
```
Non-zero for the first two means rows store dev hostnames (for example
absolute image or widget URLs). Stop and agree with GraspCore how to handle
them before restoring. If all are zero, continue.

### 5. Restore into prod (connect to the prod VPN)
```bash
MYSQL_PWD="$DBPASS" mysql -h $DB_HOST -u "$DB_USER" --ssl-mode=REQUIRED \
  --default-character-set=utf8mb4 < ~/secure/grac-dev-dump.sql
```
Prod runs the placeholder image and has no users, so no downtime matters.

### 6. Verify the restore
```bash
for t in $(MYSQL_PWD="$DBPASS" mysql -h $DB_HOST -u "$DB_USER" --ssl-mode=REQUIRED -N \
  -e "select table_name from information_schema.tables where table_schema='grac' order by 1"); do
  echo "$t $(MYSQL_PWD="$DBPASS" mysql -h $DB_HOST -u "$DB_USER" --ssl-mode=REQUIRED -N -e "select count(*) from grac.\`$t\`")"
done > ~/secure/counts-prod.txt
diff ~/secure/counts-dev.txt ~/secure/counts-prod.txt && echo "IDENTICAL"
unset DBPASS
```
Expected: `IDENTICAL` and the same table count (about 62 tables or more).
The `migrations` table must be included, so the pipeline's migration step
finds nothing to do.

### 7. Admin user
The dev admin (`abdullah@bab.plus`) is part of the data, so the account exists
in prod with the dev password. No action. Confirm after login (phase 4).

### 8. Delete the dump
```bash
shred -u ~/secure/grac-dev-dump.sql ~/secure/counts-*.txt 2>/dev/null || rm -f ~/secure/grac-dev-dump.sql
```
Keep it until phase 4 passes if you may need to restore again. Then delete it.

## Phase 2: Media files

The database lists media rows (for example `organization_media_files`). Their
files must exist in the prod bucket.

Layout (same as dev):
- public media at the bucket root: `organizations/<location_id>/...`
- private files under `private/organizations/<location_id>/...`

1. Collect the files:
   - from dev: `aws s3 sync s3://s3-media-graspcore-dev-214041897411 ~/secure/media-stage --profile graspcore-dev --region eu-central-1`
   - plus the files GraspCore still owes for the 5 media rows (their old
     `storage/app/public/organizations/...` tree).
2. Dry run, then upload (the bucket encrypts with its own key, so omit any
   `--sse` flag):
   ```bash
   aws s3 sync ~/secure/media-stage s3://s3-media-graspcore-prod-520569937554 \
     --profile graspcore-prod --region eu-central-1 --dryrun
   aws s3 sync ~/secure/media-stage s3://s3-media-graspcore-prod-520569937554 \
     --profile graspcore-prod --region eu-central-1
   ```
3. Check the count against the database:
   ```bash
   aws s3 ls s3://s3-media-graspcore-prod-520569937554/organizations/ --recursive --summarize \
     --profile graspcore-prod | tail -2
   ```
   It should match `SELECT COUNT(*) FROM organization_media_files;` (6 in the
   dev data on 2026-12-20: one file is in the dev bucket, five are still owed by
   GraspCore) plus any logo, product media and private document rows.
4. Delete `~/secure/media-stage` afterwards.

## Phase 3: Release the application (pipeline)

1. Confirm phase 0.5 (`main` contains the app).
2. In `envs/prod/terraform.tfvars`, set `pipeline_enabled = true`
   (`pipeline_source_branch = "main"` and `pipeline_manual_approval = true` are
   already set).
3. `cd envs/prod && tofu plan`, review, then `tofu apply`.
4. Open the pipeline `pipeline-graspcore-prod` in CodePipeline. If it did not
   start by itself, choose **Release change**.
5. At the **Approval** stage, approve. (An approval email goes to the alerts
   topic.) The build takes about 10 minutes: image build, push, migration
   one-off task, web rollout, worker rollout, scheduler task definition.
6. Verify:
   ```bash
   P="--profile graspcore-prod --region eu-central-1"
   aws ecs describe-services $P --cluster ecs-graspcore-prod \
     --services ecs-service-web-graspcore-prod ecs-service-worker-graspcore-prod \
     --query 'services[].[serviceName,desiredCount,runningCount,deployments[0].rolloutState,taskDefinition]' --output text
   aws ecr describe-images $P --repository-name ecr-app-graspcore-prod \
     --query 'imageDetails[].imageTags[]' --output text
   ```
   Expected: web 3/3 and worker 2/2, `COMPLETED`, an image tagged `prod-<sha>`.
7. Check that nothing is pending in the database (ECS Exec, container `app`):
   ```bash
   TASK=$(aws ecs list-tasks $P --cluster ecs-graspcore-prod --service-name ecs-service-web-graspcore-prod \
     --query 'taskArns[0]' --output text)
   aws ecs execute-command $P --cluster ecs-graspcore-prod --task $TASK --container app --interactive \
     --command "php artisan migrate:status"
   ```
   Every migration must show `Ran`.

## Phase 4: Test before any DNS change

Nothing here touches the live site. Use a Host header or your hosts file.

```bash
ALB=alb-graspcore-prod-985659308.eu-central-1.elb.amazonaws.com
IP=$(dig +short $ALB | head -1)

curl -s -o /dev/null -w 'up:     %{http_code}\n' --resolve graspcore.com:443:$IP https://graspcore.com/up
curl -s -o /dev/null -w 'home:   %{http_code}\n' --resolve graspcore.com:443:$IP https://graspcore.com/
curl -s -o /dev/null -w 'www:    %{http_code}\n' --resolve www.graspcore.com:443:$IP https://www.graspcore.com/
curl -sI --resolve graspcore.com:80:$IP http://graspcore.com/ | head -3          # 301 to https
curl -sk -o /dev/null -w 'badhost: %{http_code}\n' https://$ALB/                  # 403
```
Expected: 200, 200, 200, `301`, `403`.

Media (use a real path from `organization_media_files`):
```bash
CF=$(dig +short d1fr9q5qp3qxae.cloudfront.net | head -1)
curl -sI --resolve media.graspcore.com:443:$CF https://media.graspcore.com/<organizations/.../media/file.png> | head -1   # 200
curl -sI --resolve media.graspcore.com:443:$CF https://media.graspcore.com/private/ | head -1                              # 403
```

Browser test: temporarily add this line to `/etc/hosts` (remove it afterwards):
```
<ALB IP>  graspcore.com www.graspcore.com
<CloudFront IP>  media.graspcore.com
```
Then check, as `abdullah@bab.plus`:
1. Login works (sessions in Redis).
2. AI settings and Google pages open with no decryption error. This proves the
   APP_KEY.
3. Existing media images show (loaded from `media.graspcore.com`).
4. Upload a logo and an image: new objects appear in the prod bucket.
5. Upload a document: the worker processes it. CSV import works. Chat works.
6. Send an email through the app (for example a password reset) to a real
   address. It must arrive from `no-reply@graspcore.com`, and not in spam.
   Headers should show `dkim=pass` and `spf=pass`. The CloudWatch metrics for
   configuration set `graspcore-prod` show a Send and a Delivery.
7. `php artisan queue:failed` shows only the 109 historical `ProcessMediaUpload` rows from 2026-11-10 (they came with the old production data). No newer failures. Do not run `queue:retry all`; `queue:flush` clears them if GraspCore wants a clean list.
8. No firing alarms except autoscaling scale-in ones. Logs have no errors.

Then remove the test uploads if GraspCore does not want them in prod.

## Phase 5: Hand over to GraspCore (DNS is the last step)

Only when phases 1 to 4 all pass:
1. Send `PROD-DNS-HANDOFF-GRASPCORE.md` to GraspCore.
2. Agree a date and time. No TTL waiting period is needed: the current records already have a 300-second TTL, and GraspCore sets 60 seconds on the new records.
3. At the agreed time, GraspCore changes the records. CloudVests watches
   (phase 6).

## Phase 6: After the DNS change

1. `dig +short graspcore.com` and `www` return the ALB addresses.
2. Repeat the Phase 4 checks against the real names (no `--resolve`).
3. Watch for the first hour: ALB 5xx, target health, `queue:failed`, SES
   bounces, alarms.
4. Take a manual RDS snapshot right after go-live: `prod-after-golive`.
5. Keep the old origin untouched for at least 1 to 2 weeks (rollback).
6. After that, GraspCore raises the TTLs again. Then clean up:
   - delete the manual snapshot `prod-before-data-load` if not needed
   - remove the dev manual ALB security group rule for the engineer IP
   - consider restricting the dev environment access

## Rollback

| Situation | Action |
|---|---|
| Problem before the DNS change | Nothing to roll back. The live site is untouched. |
| Problem after the DNS change | GraspCore restores the **previous** apex and www records (saved in their hand-off checklist) and re-enables the Cloudflare proxy. Takes effect within the lowered TTL. |
| Bad deployment | Re-run the pipeline on the previous commit, or `aws ecs update-service ... --task-definition <previous revision>` for web and worker |
| Bad data | Before go-live: repeat phase 1 from the dev dump. After go-live: restore RDS from snapshot `prod-after-golive`. (`prod-before-data-load` holds only the earlier test data.) |

Rolling back DNS after real users created data in prod leaves that data only
in prod. Decide the rollback deadline with GraspCore in advance.
