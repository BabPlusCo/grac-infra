# s3

Buckets keyed by purpose, with the security baseline applied unconditionally.

| Bucket key | Resulting name |
| --- | --- |
| `media` | `s3-media-graspcore-prod-123456789012` |
| `alb-logs` | `s3-alb-logs-graspcore-prod-123456789012` |

Bucket names are globally unique across all of AWS, so the convention name
carries a suffix. `bucket_name_suffix_strategy = "account_id"` appends the
account the bucket is created in — deterministic, and reproducible if state is
ever lost. `"random"` appends a generated hex string held in state; use it when
the account ID should not be visible in a name that reaches the public.

## Not configurable

These are controls, not preferences, so the module does not expose them:

| Setting | Value | Control |
| --- | --- | --- |
| Block Public Access | all four on | FSBP S3.1, S3.8, CIS 2.1.5 |
| Object ownership | `BucketOwnerEnforced` (ACLs disabled) | FSBP S3.12 |
| Default encryption | SSE-KMS, or SSE-S3 when `kms_key_arn` is null | FSBP S3.4 |
| Bucket policy | denies any request where `aws:SecureTransport` is false | FSBP S3.5 |

The TLS-only statement uses `Principal: "*"` on a `Deny`, which is what makes
it a control rather than a grant — it applies to everyone, including roles that
are otherwise allowed.

## Encryption choice

Pass `kms_key_arn` and the bucket gets SSE-KMS with a bucket key enabled, which
cuts KMS request charges on write-heavy buckets by up to 99%. Pass null and the
bucket falls back to SSE-S3. Null is the right answer only where an AWS service
writes into the bucket and cannot be given a grant on the CMK — check the
service's own documentation before choosing it, since the fallback is silent.

## Log delivery

Four different AWS log producers authenticate four different ways; each has its
own flag rather than one catch-all:

| Flag | Principal | Used by |
| --- | --- | --- |
| `alb_log_delivery` | regional ELB account (via `aws_elb_service_account`) **and** `logdelivery.elasticloadbalancing.amazonaws.com` | ALB access logs |
| `aws_log_delivery` | `delivery.logs.amazonaws.com` | CloudFront standard logging v2, VPC flow logs to S3 |
| `logging` block | `logging.s3.amazonaws.com` | S3 server access logs — the statement is added to the *target* bucket automatically |
| `cloudfront_oac_read` | `cloudfront.amazonaws.com` | CloudFront reading the SPA/static origin |

`aws_elb_service_account` exists because regions launched before August 2022 —
eu-central-1 among them — have ELB write access logs as a per-region AWS-owned
account rather than through a service principal. The data source resolves it,
so no account ID is written literally. Both statements are emitted so the
module works unchanged in newer regions.

Every service-principal statement is conditioned on `aws:SourceAccount`, which
closes the confused-deputy path where another customer's distribution or load
balancer names your bucket as its log destination.

## CloudFront OAC and the dependency cycle

Scoping the OAC statement to `AWS:SourceArn` of the distribution is tighter
than scoping to the account — but the distribution's origin is this bucket, so
referencing the distribution ARN in the bucket policy creates a cycle. The
module therefore defaults to `AWS:SourceAccount`, and accepts
`cloudfront_oac_read.distribution_arns` for callers that break the cycle
themselves (apply once, then pass the ARN on a second apply).

## Usage

```hcl
module "s3" {
  source = "../../modules/s3"

  client_name                 = var.client_name
  environment                 = var.environment
  bucket_name_suffix_strategy = var.bucket_name_suffix_strategy

  buckets = {
    uploads = {
      kms_key_arn        = module.kms.key_arns["s3"]
      versioning_enabled = var.s3_versioning_enabled
      force_destroy      = var.s3_force_destroy
      writer_role_arns   = [module.ecs.task_role_arn]

      lifecycle_rules = [{
        id                                     = "expire-old-versions"
        enabled                                = true
        abort_incomplete_multipart_upload_days = var.s3_abort_multipart_days
        noncurrent_version_expiration_days     = var.s3_noncurrent_expiration_days
        transitions = [{
          days          = var.s3_ia_transition_days
          storage_class = "STANDARD_IA"
        }]
      }]
    }

    alb-logs = {
      # ALB log delivery cannot be granted a CMK grant in every region, so
      # this bucket uses SSE-S3.
      kms_key_arn        = null
      versioning_enabled = false
      alb_log_delivery   = true
      lifecycle_rules = [{
        id              = "expire-logs"
        enabled         = true
        expiration_days = var.log_retention_in_days
      }]
    }
  }
}
```

## Inputs

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `client_name` | `string` | yes | Client identifier, lowercase. |
| `environment` | `string` | yes | Environment identifier, lowercase. |
| `bucket_name_suffix_strategy` | `string` | yes | `account_id` or `random`. |
| `buckets` | `map(object)` | yes | Buckets keyed by purpose; see `variables.tf` for the object shape. |

Validation rejects uppercase bucket keys, unknown lifecycle storage classes,
and a `logging.target_bucket_key` that does not name another bucket in the same
call. A precondition fails the plan if a generated name exceeds S3's 63
character limit rather than letting the API reject it mid-apply.

## Outputs

| Name | Description |
| --- | --- |
| `bucket_ids` | Purpose to bucket name. |
| `bucket_arns` | Purpose to ARN. |
| `bucket_domain_names` | Purpose to global domain name. |
| `bucket_regional_domain_names` | Purpose to regional domain name — the value CloudFront origins must use. |
| `bucket_hosted_zone_ids` | Purpose to Route 53 hosted zone ID. |

## Notes

- `force_destroy` defaults to false. Setting it true lets `tofu destroy` delete
  a bucket with objects still in it, including every version; keep it false for
  anything holding client data.
- `deny_unencrypted_uploads` rejects `PutObject` calls that do not name an
  encryption method. Default encryption already encrypts such objects, so this
  is defence in depth — but it does break AWS services that upload without the
  header, which is why it is off by default.
