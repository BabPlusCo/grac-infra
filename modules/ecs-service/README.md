# ecs-service

Reusable Fargate **task definition** and **service** for one container (web, api, mailhog, …). The ECS cluster is created separately by `ecs-cluster`.

## OpenTofu vs pipeline (api + web)

| Layer | OpenTofu | CodePipeline |
|-------|----------|--------------|
| Env, secrets, CPU, memory, roles | Registers revisions (no service rollout) | Clones **latest ACTIVE** family revision, swaps image, deploys |
| Container image | Bootstrap tag in tfvars (ignored after create) | Sets `{env}-{commit}` |
| ECS service | **`ignore_changes` on `task_definition`** | `update-service` |

```text
OpenTofu apply (platform change)
  → new task def revision :N  (service unchanged)

Pipeline run
  → latest ACTIVE in family → :N
  → swap image → :N+1 → deploy service
```

### Automatic platform revisions (no manual `-replace`)

For `pipeline_managed_deployment = true`:

- **`container_definitions`** is ignored after create (pipeline owns the image).
- **`terraform_data.platform`** tracks env, secrets, and container settings. When they change, OpenTofu **replaces** the task definition resource → ECS registers a new revision.
- **CPU / memory** (top-level fields) register a new revision on a normal apply.
- The **service is never updated** by OpenTofu — run the pipeline to deploy.

Plain `tofu apply` is enough for env/secret changes. No `-replace` and no manual `update-service`.

On each new platform revision, the **container image** is taken from the **latest ACTIVE revision** in the task definition family (same as the pipeline template). Env, secrets, and other platform fields come from IaC. Bootstrap `web_image_tag` / `container_image_tag` in tfvars are only used when the family has no revision yet.

Pass **`aws_profile`** (same as the OpenTofu provider) into the module on local applies. The resolver script calls the AWS CLI; without that profile it may fail silently and fall back to the bootstrap tag.

### `skip_destroy = true`

Previous revisions stay **ACTIVE** for rollback.

### Mailhog

`pipeline_managed_deployment = false` — OpenTofu owns the task definition and service together.

## Usage

Instantiated three times in `envs/dev/main.tf`: `ecs_web`, `ecs_api`, `ecs_mailhog`.
