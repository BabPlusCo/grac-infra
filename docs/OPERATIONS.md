# Operations runbook (prod)

Set up the shell first. All commands assume it. For dev, use `graspcore-dev` and replace `prod` with `dev`.

```bash
export AWS_PROFILE=graspcore-prod AWS_REGION=eu-central-1
C=ecs-graspcore-prod
WEB=ecs-service-web-graspcore-prod
WORKER=ecs-service-worker-graspcore-prod
```

Three kinds of task run the same image (container name `app`): **web** (nginx and PHP-FPM behind the ALB),
**worker** (queue jobs) and **scheduler** (the Laravel scheduler, started by EventBridge every minute).

## Release a new version

Normal release: push to the `main` branch of `BabPlusCo/grac`, then approve in CodePipeline
([PIPELINE.md](PIPELINE.md)). It builds the image, runs the database migrations, rolls web, then worker, and registers
the scheduler's task definition.

Check which revision runs:

```bash
aws ecs describe-services --cluster $C --services $WEB $WORKER \
  --query 'services[].[serviceName,taskDefinition,runningCount,deployments[0].rolloutState]' --output text
```

## Roll back

Put the previous task definition revision back (list them with `aws ecs list-task-definitions --family-prefix
ecs-task-web-graspcore-prod`). Do web and worker the same way.

```bash
aws ecs update-service --cluster $C --service $WEB --task-definition ecs-task-web-graspcore-prod:<previous>
aws ecs wait services-stable --cluster $C --services $WEB
```

A rollback does not undo database migrations. Do not roll back past a migration without checking the migration
first. The scheduler's task definition is replaced by the next pipeline run.

## Roll the services (after a secret or setting change)

Tasks read secrets and settings **when they start**. After changing a secret, or after `tofu apply` registers a new
revision, roll the services:

```bash
for s in $WEB $WORKER; do aws ecs update-service --cluster $C --service $s --force-new-deployment >/dev/null; done
aws ecs wait services-stable --cluster $C --services $WEB $WORKER
```

The scheduler needs nothing: each run starts a fresh task.

## Secrets

Four secrets, in Secrets Manager, encrypted with the secrets key:

| Secret | Filled by | Notes |
|---|---|---|
| App key (`APP_KEY`) | By hand | **Never change it.** It decrypts stored integration keys, Google tokens and customer phone numbers |
| Database password | Generated | Rotating it also means updating the database URL secret and rolling the services |
| Database URL | Generated | |
| Redis auth token | Generated | Needs a Redis maintenance step if rotated |

Replace a value with `aws secretsmanager put-secret-value --secret-id <name> --secret-string ...`, then roll the
services. Do not print secret values in a shared terminal. OpenTofu does not overwrite them (`ignore_changes`).

## Scaling

Web: 3 to 6 tasks, worker: 2 to 4, both on CPU target tracking at 70%. Change the limits in
`ecs_web_min_capacity`, `ecs_web_max_capacity`, `ecs_worker_min_capacity`, `ecs_worker_max_capacity` and apply.
Task size is `task_cpu` and `task_memory` (prod 1 vCPU / 2 GB).

## Shell in a running task (ECS Exec)

```bash
TASK=$(aws ecs list-tasks --cluster $C --service-name $WEB --query 'taskArns[0]' --output text)
aws ecs execute-command --cluster $C --task $TASK --container app --interactive --command "php artisan migrate:status"
```

Useful commands: `php artisan migrate:status`, `php artisan queue:failed`, `php artisan platform:make-super-admin <email>`.
The 109 failed jobs from 10 November 2026 (`ProcessMediaUpload`) came with the old data. Do not run
`queue:retry all`; `queue:flush` clears them.

## Database

MariaDB 10.11 in private subnets, Multi-AZ, encrypted. Reach it through the Client VPN (see
[MANUAL-RESOURCES.md](MANUAL-RESOURCES.md)), with the endpoint, user and password read from the console and Secrets
Manager at the time. `require_secure_transport` is on, so connect with `--ssl-mode=REQUIRED`.

Restore a snapshot into a **new** instance (never over the live one):

```bash
aws rds describe-db-snapshots --db-instance-identifier rds-graspcore-prod --query 'DBSnapshots[].[DBSnapshotIdentifier,SnapshotCreateTime]' --output text
aws rds restore-db-instance-from-db-snapshot --db-instance-identifier rds-graspcore-restore \
  --db-snapshot-identifier <snapshot> --db-subnet-group-name subnet-group-rds-graspcore-prod \
  --vpc-security-group-ids <rds security group id>
```

Point-in-time restore works within the 35-day backup window (`restore-db-instance-to-point-in-time`).

## Backups

| What | Retention |
|---|---|
| RDS automated backups | 35 days, with point-in-time restore |
| Manual snapshots | `prod-before-data-load`, `prod-after-golive` (delete when no longer needed) |
| Redis snapshots | 7 daily |
| S3 media | versioning on; no expiry of old versions |
| Secrets and KMS keys | 30-day recovery window |

## Logs

| Group | Content |
|---|---|
| `log-ecs-web-graspcore-prod`, `log-ecs-worker-…`, `log-ecs-scheduler-…` | application and nginx output |
| `log-codebuild-graspcore-prod` | pipeline builds |
| `aws-waf-logs-waf-regional-graspcore-prod` | WAF |
| `/aws/rds/instance/rds-graspcore-prod/error`, `…/slowquery` | database |
| `log-redis-engine-…`, `log-redis-slow-…` | Redis |
| `log-vpc-flow-graspcore-prod` | rejected traffic |
| `graspcore-client-vpn-prod-logs` | VPN connections |

All are kept 365 days. Follow a log live: `aws logs tail log-ecs-web-graspcore-prod --follow`.

## Alarms

All alarms email the alerts topic `graspcore-prod-alerts`.

| Alarm | Meaning |
|---|---|
| `alarm-alb-elb-5xx`, `alarm-alb-target-5xx` | errors from the load balancer or the app |
| `alarm-alb-unhealthy-hosts`, `alarm-web-healthy-hosts-low` | web targets failing health checks |
| `alarm-web-running-tasks`, `alarm-worker-running-tasks` | fewer tasks than expected |
| `alarm-rds-cpu`, `-free-storage`, `-freeable-memory`, `-connections` | database pressure (connections alarm at 220) |
| `alarm-redis-memory`, `alarm-redis-evictions` | Redis memory; any eviction can drop sessions or queued jobs |
| `alarm-scheduler-not-firing`, `alarm-scheduler-failed-invocations` | scheduled tasks are not running |
| `alarm-ses-bounce-rate`, `-complaint-rate`, `-rejected` | mail reputation |
| `alarm-waf-blocked-spike` | many blocked requests |
| `alarm-pipeline-failed` | a release failed |
| `alarm-cf-media-5xx-graspcore-prod` | media CloudFront returns 5xx for more than 5% of requests (needs 20 or more requests in the period), for 10 minutes. Check the S3 origin, the access policy and the certificate. Lives in **us-east-1** and notifies `graspcore-prod-alerts-edge`, which needs at least one confirmed email subscription (see `MANUAL-RESOURCES.md`) |

Two scale-in alarms named `TargetTracking-…AlarmLow` sit in ALARM most of the time. They are normal.

## Troubleshooting

| Symptom | Check |
|---|---|
| Site returns 502 or 503 | target health in the ALB console; `log-ecs-web-…`; recent deployment |
| Login works but the AI settings page fails | the app key: was `APP_KEY` changed, or the services not rolled after a change |
| Images missing | the file exists in the media bucket; `media.graspcore.com` resolves to the media distribution |
| Emails not arriving | SES in production access; the sender is `no-reply@graspcore.com`; SES metrics for configuration set `graspcore-prod`; worker logs |
| Jobs not running | `alarm-worker-running-tasks`; `php artisan queue:failed`; Redis alarms |
| Database connections fail from the VPN | the VPN tunnel MTU (see the release runbook); the rule from the VPN security group to RDS |
