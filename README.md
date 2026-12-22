# GraspCore (grac) — AWS infrastructure

OpenTofu IaC for the **grac** Laravel 12 + Inertia/Vue app on AWS **eu-central-1**.

```text
Internet → WAF → ALB → ECS web (nginx + php-fpm, single app image)
                         ↓
                   ECS worker (queue:work, same image)
EventBridge (1/min) → ECS RunTask (schedule:run, same image)

RDS MariaDB 10.11 | ElastiCache Redis 7 | S3 media
```

| | Dev | Prod |
|---|---|---|
| Account | `214041897411` | `520569937554` |
| CLI profile | `graspcore-dev` | `graspcore-prod` |
| VPC CIDR | `10.100.0.0/16` | `10.110.0.0/16` |
| Domain | `dev.graspcore.com` | `graspcore.com` (+ `www`) |
| Management account | `880463889833`, profile `graspcore-management` | |

App repo: `BabPlusCo/grac` (Dockerfile, buildspec.yml, scripts/migrate.sh).

```bash
export AWS_PROFILE=graspcore-dev
aws sso login --profile graspcore-dev
cd envs/dev
tofu init && tofu plan -out=tfplan && tofu apply tfplan
```

State: `s3-tfstate-graspcore-dev-214041897411`, lock table `dynamodb-lock-graspcore-dev`.

## Media storage

Public media (logos, media-center images) is at the bucket root under `organizations/<location_id>/...` and is served by
CloudFront (`tofu output media_base_url`, passed to the app as `AWS_URL`). Only the `organizations/*` prefix is exposed.
Private files (documents, imports) are under `private/organizations/<location_id>/...` and are never served by CloudFront.

Existing files from a local installation keep their paths. Do not pass `--sse`: the bucket encrypts with its own KMS key.

    aws s3 sync <app>/storage/app/public/ s3://<media bucket>/ --profile graspcore-<env>
    aws s3 sync <app>/storage/app/private/ s3://<media bucket>/private/ --profile graspcore-<env>

## Documentation

| Document | Content |
|---|---|
| [docs/OPERATIONS.md](docs/OPERATIONS.md) | day-to-day runbook: releases, rollback, secrets, scaling, database, logs, alarms |
| [docs/PIPELINE.md](docs/PIPELINE.md) | the deployment pipeline |
| [docs/PROD-RELEASE-RUNBOOK.md](docs/PROD-RELEASE-RUNBOOK.md) | the production release and data load |
| [docs/PROD-DNS-HANDOFF-GRASPCORE.md](docs/PROD-DNS-HANDOFF-GRASPCORE.md), [docs/DNS.md](docs/DNS.md) | DNS records and rules (Cloudflare) |
| [docs/WAF.md](docs/WAF.md) | WAF rules and the staged move to blocking |
| [docs/MANUAL-RESOURCES.md](docs/MANUAL-RESOURCES.md) | everything created by hand, outside this code |
| [docs/SECURITY-POSTURE.md](docs/SECURITY-POSTURE.md) | account security services (`scripts/enable-account-security.sh`) |
| [docs/architecture/](docs/architecture/) | editable architecture diagram (draw.io) |
