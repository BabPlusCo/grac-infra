# kms

Customer-managed KMS keys, one per service, each with automatic rotation and a
per-service alias.

| Item | Value |
| --- | --- |
| Key name (tag) | `kms-{service}-{client}-{environment}` |
| Alias | `alias/kms-{service}-{client}-{environment}` |
| Rotation | Always enabled; interval configurable (90-2560 days) |

Rotation is not a variable. CIS AWS Foundations 3.6 and AWS FSBP `KMS.4`
require it on every customer-managed key, so the module hardcodes
`enable_key_rotation = true` and exposes only `rotation_period_in_days`.

## Key policy

Each key gets up to five statements, all built from `aws_caller_identity` and
`aws_partition` data sources — no account ID or partition is written literally.

1. **`EnableIAMPoliciesInThisAccount`** — `kms:*` for the account root. Without
   it, IAM policies in the account have no effect on the key and the key
   becomes unmanageable. This is the AWS-documented default and the only
   wildcard action in the repository.
2. **`AllowKeyAdministration`** — management actions for
   `administrator_role_arns`. Deliberately excludes `Encrypt`/`Decrypt`, so a
   key administrator cannot read data protected by the key.
3. **`AllowCryptographicOperations`** — `Encrypt`, `Decrypt`, `ReEncryptFrom`,
   `ReEncryptTo`, `GenerateDataKey`, `GenerateDataKeyWithoutPlaintext`,
   `DescribeKey` for `user_role_arns`. Enumerated rather than `kms:Encrypt*`.
4. **`AllowGrantsForAWSResources`** — `CreateGrant`/`ListGrants`/`RevokeGrant`
   conditioned on `kms:GrantIsForAWSResource`, which RDS, ElastiCache and AWS
   Backup need to encrypt storage on a principal's behalf.
5. **`AllowService<name>`** — one statement per entry in `service_principals`,
   conditioned on `aws:SourceAccount` for this account unless the caller
   supplies a narrower condition. This closes the confused-deputy path where
   another account's resource in the same service asks AWS to use the key.

## Usage

```hcl
module "kms" {
  source = "../../modules/kms"

  client_name = var.client_name
  environment = var.environment

  keys = {
    rds = {
      description             = "RDS PostgreSQL storage encryption"
      deletion_window_in_days = var.kms_deletion_window_in_days
      rotation_period_in_days = var.kms_rotation_period_in_days
      user_role_arns          = [data.aws_caller_identity.current.arn]
    }
    logs = {
      description             = "CloudWatch Logs encryption"
      deletion_window_in_days = var.kms_deletion_window_in_days
      rotation_period_in_days = var.kms_rotation_period_in_days
      service_principals = [{
        service = "logs.${var.aws_region}.amazonaws.com"
        condition = {
          # CloudWatch Logs does not pass aws:SourceAccount; it identifies
          # itself through the encryption context instead.
          test     = "ArnLike"
          variable = "kms:EncryptionContext:aws:logs:arn"
          values   = ["arn:aws:logs:${var.aws_region}:${var.account_id}:log-group:*"]
        }
      }]
    }
  }
}
```

Referencing a key elsewhere: `module.kms.key_arns["rds"]`.

## Inputs

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `client_name` | `string` | yes | Client identifier, lowercase. |
| `environment` | `string` | yes | Environment identifier, lowercase. |
| `keys` | `map(object)` | yes | Keys to create, keyed by service. See `variables.tf` for the full object shape. |

Per-key fields: `description`, `deletion_window_in_days` (7-30),
`rotation_period_in_days` (90-2560, default 365), `multi_region`,
`administrator_role_arns`, `user_role_arns`, `service_principals`.

## Outputs

| Name | Description |
| --- | --- |
| `key_arns` | Service key to key ARN. |
| `key_ids` | Service key to key ID. |
| `alias_names` | Service key to alias name. |
| `alias_arns` | Service key to alias ARN. |

## Notes

- Deleting a key is irreversible after the deletion window elapses, and every
  object encrypted under it becomes permanently unreadable. `tofu destroy`
  schedules deletion rather than deleting immediately, which is why the window
  is a required input rather than a default.
- Tags other than `Name` come from `default_tags` on the provider.
