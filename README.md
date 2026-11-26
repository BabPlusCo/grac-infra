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
| Domain | `dev.graspcore.com` | TBD |

App repo: `BabPlusCo/grac` (Dockerfile, buildspec.yml, scripts/migrate.sh).

```bash
export AWS_PROFILE=graspcore-dev
aws sso login --profile graspcore-dev
cd envs/dev
tofu init && tofu plan -out=tfplan && tofu apply tfplan
```

State: `s3-tfstate-graspcore-dev-214041897411`, lock table `dynamodb-lock-graspcore-dev`.

## Media storage

Logos and media center images are in the private `media` bucket and served by
CloudFront (`tofu output media_base_url`, passed to the app as `AWS_URL`).
Anyone with an object's URL can read it, so keep private files out of this bucket.

Existing files from a local installation keep their paths:

    aws s3 sync <app>/storage/app/public/organizations \
      "s3://$(tofu -chdir=envs/dev output -raw media_bucket)/organizations" \
      --profile graspcore-dev
