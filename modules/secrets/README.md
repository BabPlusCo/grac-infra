# secrets

Secrets Manager entries encrypted with a customer-managed KMS key, with
optional Lambda-backed rotation.

| Secret key | Resulting name |
| --- | --- |
| `redis-auth` | `secret-redis-auth-graspcore-prod` |
| `app-key` | `secret-app-key-graspcore-prod` |

## What does not belong here

The **RDS master password**. The `rds` module sets
`manage_master_user_password = true`, which has RDS generate the credential,
store it in its own Secrets Manager entry and rotate it — so the password never
passes through OpenTofu state at all. Managing it here would be strictly worse.

This module is for the secrets with no such native option: the ElastiCache
AUTH token, application signing keys, third-party API credentials.

## Generated values and state

`generate_password = true` writes the generated value into OpenTofu state.
State is therefore sensitive, which is why the backend bucket is SSE-KMS with
Block Public Access and no public policy. The alternative — `secret_string`
fed from a `TF_VAR_` environment variable — keeps the value out of the
repository but not out of state, since OpenTofu records every input it is
given. There is no configuration in which a value passed through OpenTofu stays
out of state; the difference is only whether it is also in git.

`special_characters` is the exact set of non-alphanumerics allowed in a
generated value. The default omits quotes, backslash, `@` and `/`, all of which
ElastiCache AUTH tokens and most connection-string parsers reject.

## Rotation and drift

`aws_secretsmanager_secret_version` carries
`lifecycle { ignore_changes = [secret_string] }`. Without it, every apply after
a rotation would roll the secret back to the value OpenTofu created — quietly
breaking whatever had already picked up the rotated one. Rotating deliberately
means invoking the rotation, not running `tofu apply`.

Consequence: changing `password_length` regenerates the random value in state
but does **not** push it to Secrets Manager. To force a new value, taint the
version or rotate it out of band.

## Usage

```hcl
module "secrets" {
  source = "../../modules/secrets"

  client_name = var.client_name
  environment = var.environment
  kms_key_arn = module.kms.key_arns["secrets"]

  secrets = {
    redis-auth = {
      description             = "ElastiCache Redis AUTH token"
      generate_password       = true
      password_length         = var.redis_auth_token_length
      recovery_window_in_days = var.secret_recovery_window_in_days
    }

    app-session-key = {
      description             = "Express session signing key"
      generate_password       = true
      password_length         = var.app_session_key_length
      recovery_window_in_days = var.secret_recovery_window_in_days
    }
  }
}
```

ECS consumes these by ARN, never by value:

```hcl
secrets = [{
  name      = "REDIS_AUTH_TOKEN"
  valueFrom = module.secrets.secret_arns["redis-auth"]
}]
```

## Inputs

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `client_name` | `string` | yes | Client identifier, lowercase. |
| `environment` | `string` | yes | Environment identifier, lowercase. |
| `kms_key_arn` | `string` | yes | CMK encrypting every secret in this call. |
| `secrets` | `map(object)` | yes | Secrets keyed by purpose. Marked sensitive. |

Validation rejects an entry that sets both `generate_password` and
`secret_string`, or neither.

## Outputs

| Name | Description |
| --- | --- |
| `secret_arns` | Purpose to ARN — pass this to ECS. |
| `secret_names` | Purpose to name. |
| `secret_values` | Purpose to plaintext value. **Sensitive.** |

Use `secret_values` only where a resource needs the value at apply time — the
ElastiCache AUTH token is the one real case, because the replication group
takes the token itself rather than a reference to it.

## Notes

- `recovery_window_in_days = 0` deletes immediately on destroy. Anything else
  (7-30) leaves the secret recoverable, and blocks re-creating a secret of the
  same name until the window expires — which is what makes repeated
  create/destroy cycles in dev fail with `InvalidRequestException`.
