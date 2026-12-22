# Deployment pipeline

Both environments have a pipeline in the code. Dev is enabled and builds from `development`. Prod is enabled and
builds from `main`, **with a manual approval before it builds and deploys**.

```
git push to the environment's branch of BabPlusCo/grac
  └─► CodePipeline (pipeline-graspcore-<env>)
        Source        GitHub, through CodeConnections
        Approval      prod only: approve in the console
        BuildAndDeploy  CodeBuild (buildspec.yml in the application repository)
          1. build the image, tag <env>-<commit>, push to ECR
          2. register new task definition revisions (current ones, new image)
          3. run database migrations in a one-off task (scripts/migrate.sh in the application repository), wait for it to finish
          4. update the web service and wait; then the worker service and wait
          5. register the scheduler's task definition (EventBridge starts it every minute)
```

A failed run raises `alarm-pipeline-failed` on the alerts topic. The first prod run took about 10 minutes, mostly
pushing the image, the migration task and waiting for ECS to become stable (the image build itself is about
100 seconds).

## Who owns what

| Owner | Decides |
|---|---|
| Pipeline | the image tag of the `app` container, and which task definition revision web, worker and scheduler run |
| OpenTofu | everything else: environment variables, secrets, CPU and memory, command, roles, task counts, networking |

`tofu apply` never deploys an application version. When it changes a setting, it registers a new revision but does
**not** restart running tasks: the next pipeline run picks it up, or roll the services yourself
([OPERATIONS.md](OPERATIONS.md#roll-the-services-after-a-secret-or-setting-change)).

## Release

1. Merge into the environment's branch (`development` for dev, `main` for prod).
2. Open the pipeline in CodePipeline and check the **source commit** is the one you expect.
3. Prod: approve at the Approval stage. An email goes to the alerts topic.
4. Wait for BuildAndDeploy to succeed, then check:

```bash
aws ecs describe-services --cluster ecs-graspcore-prod \
  --services ecs-service-web-graspcore-prod ecs-service-worker-graspcore-prod \
  --query 'services[].[serviceName,desiredCount,runningCount,deployments[0].rolloutState,taskDefinition]' --output text
aws ecr describe-images --repository-name ecr-app-graspcore-prod --query 'imageDetails[].imageTags[]' --output text
```

Expected: `COMPLETED`, the new image tag, web 3/3 and worker 2/2 (prod). If the migration task fails, the build stops
before any service is changed.

## Notes

- **Do not approve a run when the source commit is wrong.** The approval is the gate before the build and migration.
- The image tag is `prod-<first 7 characters of the commit>`; old tags are kept (the last 10 tagged images).
- Both CodeBuild cache modes (Docker layer and source) are on.
- The pipeline needs the GitHub connection to be *Available* ([MANUAL-RESOURCES.md](MANUAL-RESOURCES.md)).

## If it fails

| Failure | Cause |
|---|---|
| Source: branch not found | the connection is not authorised for the repository, or points to another GitHub account |
| Build: Docker or npm errors | see the CodeBuild log `log-codebuild-graspcore-<env>` |
| Migration task fails | read the task's logs in `log-ecs-web-…`; nothing was deployed. Fix the migration and run again |
| Deploy: service does not become stable | the ECS deployment circuit breaker rolled back; check target health and application logs |

## Recommended later

- Add a smoke test of `https://graspcore.com/up` at the end of the build.
- Keep `pipeline_manual_approval = true` in prod.
- Consider a shorter push-to-production path only after tests run in the pipeline.
