# ecr

Container repositories, keyed by application.

| Repository key | Resulting name |
| --- | --- |
| `app` | `ecr-app-graspcore-prod` |

## Not configurable

| Setting | Value | Control |
| --- | --- | --- |
| `scan_on_push` | `true` | AWS FSBP ECR.1 |
| `encryption_type` | `KMS` with the supplied CMK | ECR.2 |

## Immutable tags

`image_tag_mutability = "IMMUTABLE"` prevents a tag being repointed at a
different image. It is what makes a task definition pinned to `v1.4.2` a
statement about *which bytes run*, rather than about whatever was last pushed
under that name. The variable exists because a dev registry that CI pushes
`latest` to on every commit needs `MUTABLE`; production should not.

## Lifecycle policy

Two rules, evaluated in priority order:

1. **Untagged images** expire `untagged_expiry_days` after push. These are
   almost always layers orphaned when a tag was moved, and nothing pulls them.
2. **Tagged images** are capped at `tagged_image_count` per prefix in
   `tagged_image_prefixes`.

Validation rejects an empty prefix list or a count below 1, because ECR reads
an unmatched `tagPrefixList` as "no restriction" — a policy that would expire
every tagged image in the repository, including the one currently running.

Keep `tagged_image_count` comfortably above the number of versions you might
need to roll back through. ECR will delete an image that a running task
definition still references; the running tasks survive, but a scale-out or
redeploy afterwards fails to pull.

## Cross-account pull

`pull_account_ids` grants read-only pull to other accounts — for promoting an
image built in one environment into another. The statement carries no push
actions: promotion between accounts is CI pushing into the target registry,
not one account writing into another's.

## Usage

```hcl
module "ecr" {
  source = "../../modules/ecr"

  client_name = var.client_name
  environment = var.environment
  kms_key_arn = module.kms.key_arns["ecr"]

  repositories = {
    api = {
      image_tag_mutability  = var.ecr_image_tag_mutability
      force_delete          = var.ecr_force_delete
      untagged_expiry_days  = var.ecr_untagged_expiry_days
      tagged_image_count    = var.ecr_tagged_image_count
      tagged_image_prefixes = var.ecr_tagged_image_prefixes
    }
  }
}
```

## Inputs

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `client_name` | `string` | yes | Client identifier, lowercase. |
| `environment` | `string` | yes | Environment identifier, lowercase. |
| `kms_key_arn` | `string` | yes | CMK encrypting image layers. |
| `repositories` | `map(object)` | yes | Repositories keyed by application. |

## Outputs

| Name | Description |
| --- | --- |
| `repository_urls` | Application to repository URL — what `docker push` and task definitions use. |
| `repository_arns` | Application to ARN — for scoping the ECS execution role's pull permissions. |
| `repository_names` | Application to name. |
| `registry_id` | Account ID holding the registry. |
