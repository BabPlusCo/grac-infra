# ---------------------------------------------------------------------------
# ecs-service
#
# Fargate task definition and service (cluster is external). Supports optional
# ALB registration, Cloud Map service discovery, and flexible ingress rules.
#
# Two IAM roles, deliberately separate:
#   execution role - what the ECS agent may do on the task's behalf before it
#                    starts: pull the image, read the secrets, write logs.
#   task role      - what the application itself may do once running.
# Collapsing them would hand the application its own image-pull and
# secret-reading permissions for no reason.
# ---------------------------------------------------------------------------

data "aws_region" "current" {}

data "aws_partition" "current" {}

module "naming" {
  source      = "../naming"
  client_name = var.client_name
  environment = var.environment

  resource_types = [
    "ecs-service-${var.service_key}",
    "ecs-task-${var.service_key}",
    "ecs-sg-${var.service_key}",
    "log-ecs-${var.service_key}",
    "role-ecs-execution-${var.service_key}",
    "role-ecs-task-${var.service_key}",
  ]
}

locals {
  # var.secrets values are task-definition valueFrom strings, which may carry a
  # "<arn>:<json-key>:<version-stage>:<version-id>" suffix to select one field
  # out of a JSON secret. That suffix is not part of the ARN: passed verbatim
  # into an IAM policy it produces a resource that matches nothing, and the
  # ECS agent fails with AccessDenied when it tries to resolve the secret.
  #
  # A secret ARN is exactly seven colon-separated fields
  # (arn:aws:secretsmanager:<region>:<account>:secret:<name-suffix>), so
  # truncating to seven yields the base ARN whether or not a suffix was used.
  secret_arns = distinct([
    for value in values(var.secrets) :
    join(":", slice(split(":", value), 0, 7))
  ])

  # Autoscaling policies are created only for the targets that were given a
  # value, so an environment can scale on requests alone without inheriting a
  # CPU policy that fights it.
  scaling_policies = merge(
    var.autoscaling_cpu_target != null ? { cpu = var.autoscaling_cpu_target } : {},
    var.autoscaling_memory_target != null ? { memory = var.autoscaling_memory_target } : {},
    var.autoscaling_request_count_target != null ? { requests = var.autoscaling_request_count_target } : {},
  )
}

# ---------------------------------------------------------------------------
# Networking
# ---------------------------------------------------------------------------

resource "aws_security_group" "this" {
  name        = module.naming.names["ecs-sg-${var.service_key}"]
  description = "Task traffic for ${module.naming.names["ecs-service-${var.service_key}"]}"
  vpc_id      = var.vpc_id

  tags = {
    Name = module.naming.names["ecs-sg-${var.service_key}"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "from_alb" {
  count = var.register_with_alb ? 1 : 0

  security_group_id            = aws_security_group.this.id
  description                  = "Application traffic from the load balancer"
  referenced_security_group_id = var.alb_security_group_id
  from_port                    = var.container_port
  to_port                      = var.container_port
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "from_peers" {
  for_each = { for index, rule in var.ingress_security_group_rules : tostring(index) => rule }

  security_group_id            = aws_security_group.this.id
  description                  = each.value.description
  referenced_security_group_id = each.value.security_group_id
  from_port                    = each.value.port
  to_port                      = each.value.port
  ip_protocol                  = "tcp"
}

# Image pulls, Secrets Manager, CloudWatch and any third-party API the
# application calls. HTTPS only - there is no plaintext egress anywhere.
resource "aws_vpc_security_group_egress_rule" "https" {
  for_each = toset(var.https_egress_cidr_blocks)

  security_group_id = aws_security_group.this.id
  description       = "HTTPS to ${each.value}"
  cidr_ipv4         = each.value
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "additional_cidr" {
  for_each = { for rule in var.additional_egress_cidr_rules : "${rule.cidr_ipv4}-${rule.port}" => rule }

  security_group_id = aws_security_group.this.id
  description       = each.value.description
  cidr_ipv4         = each.value.cidr_ipv4
  from_port         = each.value.port
  to_port           = each.value.port
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "additional_sg" {
  for_each = { for index, rule in var.additional_egress_security_group_rules : tostring(index) => rule }

  security_group_id            = aws_security_group.this.id
  description                  = each.value.description
  referenced_security_group_id = each.value.security_group_id
  from_port                    = each.value.port
  to_port                      = each.value.port
  ip_protocol                  = "tcp"
}

# ---------------------------------------------------------------------------
# IAM: execution role
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "task_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }

    # Confines the trust to task ARNs in this account, so another account's
    # ECS service cannot assume these roles.
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:ecs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_iam_role" "execution" {
  name               = module.naming.names["role-ecs-execution-${var.service_key}"]
  description        = "Pulls the image, reads secrets and writes logs for ${module.naming.names["ecs-service-${var.service_key}"]}"
  assume_role_policy = data.aws_iam_policy_document.task_assume_role.json
}

data "aws_iam_policy_document" "execution" {
  # GetAuthorizationToken is account-wide by design: the token is not tied to a
  # repository, so AWS provides no resource to scope it to.
  statement {
    sid       = "ECRAuthorization"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "ECRPullFromNamedRepositories"
    effect = "Allow"

    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
    ]

    resources = var.ecr_repository_arns
  }

  statement {
    sid    = "WriteApplicationLogs"
    effect = "Allow"

    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]

    resources = ["${aws_cloudwatch_log_group.app.arn}:*"]
  }

  dynamic "statement" {
    for_each = length(local.secret_arns) > 0 ? [1] : []

    content {
      sid       = "ReadTaskSecrets"
      effect    = "Allow"
      actions   = ["secretsmanager:GetSecretValue"]
      resources = local.secret_arns
    }
  }

  # Secrets Manager hands back ciphertext; the execution role is the principal
  # that decrypts it, so it needs kms:Decrypt on every key protecting a secret
  # in var.secrets - not just on kms_key_arn, which only covers the log groups
  # and the ECS Exec channel.
  #
  # These are genuinely different keys: the RDS master credential is encrypted
  # with the rds key, application secrets with the secrets key, log groups with
  # the logs key. Granting only the last produces
  # "AccessDeniedException: Access to KMS is not allowed" at task start, with
  # the task never reaching a running state.
  statement {
    sid       = "DecryptTaskSecretsAndLogs"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = distinct(concat([var.kms_key_arn], var.secrets_kms_key_arns))
  }
}

resource "aws_iam_role_policy" "execution" {
  name   = module.naming.names["role-ecs-execution-${var.service_key}"]
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution.json
}

# ---------------------------------------------------------------------------
# IAM: task role
# ---------------------------------------------------------------------------

resource "aws_iam_role" "task" {
  name               = module.naming.names["role-ecs-task-${var.service_key}"]
  description        = "Permissions the application itself holds at runtime"
  assume_role_policy = data.aws_iam_policy_document.task_assume_role.json
}

data "aws_iam_policy_document" "task" {
  # ECS Exec opens a bidirectional channel through SSM Messages. The API takes
  # no resource, so it cannot be scoped further than the action list.
  dynamic "statement" {
    for_each = var.enable_execute_command ? [1] : []

    content {
      sid    = "ECSExecSessionChannel"
      effect = "Allow"

      actions = [
        "ssmmessages:CreateControlChannel",
        "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel",
        "ssmmessages:OpenDataChannel",
      ]

      resources = ["*"]
    }
  }

  dynamic "statement" {
    for_each = var.enable_execute_command ? [1] : []

    content {
      sid       = "ECSExecSessionLogging"
      effect    = "Allow"
      actions   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
      resources = var.exec_log_group_arn != null ? ["${var.exec_log_group_arn}:*"] : []
    }
  }

  # The exec agent looks the log group up to confirm it is encrypted, and
  # refuses the session when it cannot. DescribeLogGroups takes no log group
  # resource, so it cannot be scoped.
  dynamic "statement" {
    for_each = var.enable_execute_command ? [1] : []

    content {
      sid       = "ECSExecLogGroupLookup"
      effect    = "Allow"
      actions   = ["logs:DescribeLogGroups"]
      resources = ["*"]
    }
  }

  # With a customer-managed key on the cluster's exec configuration, the task
  # role is the principal that derives the session data key. Without this,
  # execute-command fails at connection time rather than at apply.
  dynamic "statement" {
    for_each = var.enable_execute_command ? [1] : []

    content {
      sid       = "ECSExecSessionEncryption"
      effect    = "Allow"
      actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
      resources = [var.kms_key_arn]
    }
  }

  dynamic "statement" {
    for_each = { for statement in var.task_policy_statements : statement.sid => statement }

    content {
      sid       = statement.value.sid
      effect    = statement.value.effect
      actions   = statement.value.actions
      resources = statement.value.resources
    }
  }
}

resource "aws_iam_role_policy" "task" {
  name   = module.naming.names["role-ecs-task-${var.service_key}"]
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.task.json
}

# ---------------------------------------------------------------------------
# Task definition
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "app" {
  name              = module.naming.names["log-ecs-${var.service_key}"]
  retention_in_days = var.log_retention_in_days
  kms_key_id        = var.kms_key_arn
}

# When pipeline_managed_deployment is true, container_definitions is ignored
# after create so OpenTofu does not fight the pipeline over the image tag.
# Platform fields that live inside container_definitions are tracked here;
# any change replaces the task definition resource, which registers a new
# revision without updating the ECS service (see aws_ecs_service.pipeline).
resource "terraform_data" "platform" {
  count = var.pipeline_managed_deployment ? 1 : 0

  input = {
    environment_variables    = var.environment_variables
    secrets                  = var.secrets
    container_command        = var.container_command
    container_health_check   = var.container_health_check
    readonly_root_filesystem = var.readonly_root_filesystem
    tmpfs_size_mib           = var.tmpfs_size_mib
    container_port           = var.container_port
  }
}

# Latest ACTIVE revision in the family — same source the pipeline uses as its
# template. Platform-only applies copy the running image tag instead of the
# bootstrap tag in tfvars. External lookup avoids plan failure when the family
# does not exist yet (greenfield).
data "external" "resolved_container_image" {
  count = var.pipeline_managed_deployment ? 1 : 0

  program = ["${path.module}/scripts/resolve_container_image.sh"]

  query = {
    family         = module.naming.names["ecs-task-${var.service_key}"]
    container_name = var.container_name
    fallback_image = var.container_image
    region         = data.aws_region.current.region
    profile        = coalesce(var.aws_profile, "")
  }
}

locals {
  # Pipeline mode: image from latest ACTIVE family revision, falling back to the
  # bootstrap tag when the family does not exist yet (first apply).
  resolved_container_image = var.pipeline_managed_deployment ? data.external.resolved_container_image[0].result.image : var.container_image

  port_mappings = concat(
    [{
      name          = var.container_name
      containerPort = var.container_port
      hostPort      = var.container_port
      protocol      = "tcp"
      appProtocol   = "http"
    }],
    [
      for port in var.additional_container_ports : {
        name          = "${var.container_name}-${port}"
        containerPort = port
        hostPort      = port
        protocol      = "tcp"
        appProtocol   = "http"
      }
    ],
  )

  container_definitions = jsonencode([
    merge(
      {
        name      = var.container_name
        image     = local.resolved_container_image
        essential = true

        portMappings = local.port_mappings

        environment = [
          for name, value in var.environment_variables : {
            name  = name
            value = value
          }
        ]

        # Resolved by the ECS agent at task start. The values never appear in
        # the task definition, so DescribeTaskDefinition discloses nothing.
        secrets = [
          for name, arn in var.secrets : {
            name      = name
            valueFrom = arn
          }
        ]

        readonlyRootFilesystem = var.readonly_root_filesystem

        # Reaps zombie processes; without it a Node process that spawns
        # children leaves them behind and the task eventually exhausts its PIDs.
        linuxParameters = merge(
          { initProcessEnabled = true },
          var.tmpfs_size_mib > 0 ? {
            tmpfs = [{
              containerPath = "/tmp"
              size          = var.tmpfs_size_mib
              mountOptions  = ["noexec", "nosuid"]
            }]
          } : {},
        )

        logConfiguration = {
          logDriver = "awslogs"
          options = {
            awslogs-group         = aws_cloudwatch_log_group.app.name
            awslogs-region        = data.aws_region.current.region
            awslogs-stream-prefix = var.container_name
          }
        }
      },
      length(var.container_command) > 0 ? { command = var.container_command } : {},
      var.container_health_check != null ? {
        healthCheck = {
          command     = var.container_health_check.command
          interval    = var.container_health_check.interval
          timeout     = var.container_health_check.timeout
          retries     = var.container_health_check.retries
          startPeriod = var.container_health_check.start_period
        }
      } : {},
    )
  ])

  task_definition_arn = (
    var.pipeline_managed_deployment
    ? aws_ecs_task_definition.pipeline[0].arn
    : aws_ecs_task_definition.managed[0].arn
  )

  ecs_service = (
    var.pipeline_managed_deployment
    ? aws_ecs_service.pipeline[0]
    : aws_ecs_service.managed[0]
  )
}

resource "aws_ecs_task_definition" "managed" {
  count = var.pipeline_managed_deployment ? 0 : 1

  family                   = module.naming.names["ecs-task-${var.service_key}"]
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn
  skip_destroy             = true
  container_definitions    = local.container_definitions

  runtime_platform {
    cpu_architecture        = var.cpu_architecture
    operating_system_family = "LINUX"
  }

  tags = {
    Name = module.naming.names["ecs-task-${var.service_key}"]
  }
}

resource "aws_ecs_task_definition" "pipeline" {
  count = var.pipeline_managed_deployment ? 1 : 0

  family                   = module.naming.names["ecs-task-${var.service_key}"]
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn
  skip_destroy             = true
  container_definitions    = local.container_definitions

  runtime_platform {
    cpu_architecture        = var.cpu_architecture
    operating_system_family = "LINUX"
  }

  lifecycle {
    ignore_changes = [container_definitions]

    replace_triggered_by = [
      terraform_data.platform[0],
    ]
  }

  tags = {
    Name = module.naming.names["ecs-task-${var.service_key}"]
  }
}

# ---------------------------------------------------------------------------
# Service
#
# Pipeline-managed services ignore task_definition on the service resource:
# CodePipeline registers revisions and updates the service outside OpenTofu.
# ignore_changes on container_definitions alone only stops task-def drift, not
# the service pointing at the pipeline's newer revision.
# ---------------------------------------------------------------------------

resource "aws_ecs_service" "pipeline" {
  count = var.pipeline_managed_deployment ? 1 : 0

  name            = module.naming.names["ecs-service-${var.service_key}"]
  cluster         = var.cluster_id
  task_definition = local.task_definition_arn
  desired_count   = var.desired_count

  dynamic "capacity_provider_strategy" {
    for_each = var.capacity_provider_strategy

    content {
      capacity_provider = capacity_provider_strategy.value.capacity_provider
      weight            = capacity_provider_strategy.value.weight
      base              = capacity_provider_strategy.value.base
    }
  }

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [aws_security_group.this.id]
    assign_public_ip = false
  }

  dynamic "load_balancer" {
    for_each = var.register_with_alb ? [1] : []

    content {
      target_group_arn = var.target_group_arn
      container_name   = var.container_name
      container_port   = var.container_port
    }
  }

  dynamic "service_registries" {
    for_each = var.enable_service_discovery ? [1] : []

    content {
      registry_arn   = var.service_registry_arn
      container_name = var.container_name
    }
  }

  health_check_grace_period_seconds = var.health_check_grace_period_seconds

  deployment_minimum_healthy_percent = var.deployment_minimum_healthy_percent
  deployment_maximum_percent         = var.deployment_maximum_percent

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  enable_execute_command = var.enable_execute_command
  propagate_tags         = "SERVICE"
  wait_for_steady_state  = var.wait_for_steady_state

  tags = {
    Name = module.naming.names["ecs-service-${var.service_key}"]
  }

  depends_on = [aws_iam_role_policy.execution]

  lifecycle {
    ignore_changes = [task_definition]
  }
}

resource "aws_ecs_service" "managed" {
  count = var.pipeline_managed_deployment ? 0 : 1

  name            = module.naming.names["ecs-service-${var.service_key}"]
  cluster         = var.cluster_id
  task_definition = local.task_definition_arn
  desired_count   = var.desired_count

  dynamic "capacity_provider_strategy" {
    for_each = var.capacity_provider_strategy

    content {
      capacity_provider = capacity_provider_strategy.value.capacity_provider
      weight            = capacity_provider_strategy.value.weight
      base              = capacity_provider_strategy.value.base
    }
  }

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [aws_security_group.this.id]
    assign_public_ip = false
  }

  dynamic "load_balancer" {
    for_each = var.register_with_alb ? [1] : []

    content {
      target_group_arn = var.target_group_arn
      container_name   = var.container_name
      container_port   = var.container_port
    }
  }

  dynamic "service_registries" {
    for_each = var.enable_service_discovery ? [1] : []

    content {
      registry_arn   = var.service_registry_arn
      container_name = var.container_name
    }
  }

  health_check_grace_period_seconds = var.health_check_grace_period_seconds

  deployment_minimum_healthy_percent = var.deployment_minimum_healthy_percent
  deployment_maximum_percent         = var.deployment_maximum_percent

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  enable_execute_command = var.enable_execute_command
  propagate_tags         = "SERVICE"
  wait_for_steady_state  = var.wait_for_steady_state

  tags = {
    Name = module.naming.names["ecs-service-${var.service_key}"]
  }

  depends_on = [aws_iam_role_policy.execution]
}

# ---------------------------------------------------------------------------
# Autoscaling
# ---------------------------------------------------------------------------

resource "aws_appautoscaling_target" "this" {
  count = var.enable_autoscaling ? 1 : 0

  service_namespace  = "ecs"
  resource_id        = "service/${var.cluster_name}/${local.ecs_service.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = var.min_capacity
  max_capacity       = var.max_capacity
}

resource "aws_appautoscaling_policy" "cpu" {
  count = var.enable_autoscaling && contains(keys(local.scaling_policies), "cpu") ? 1 : 0

  name               = "${module.naming.names["ecs-service-${var.service_key}"]}-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  resource_id        = aws_appautoscaling_target.this[0].resource_id
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = var.autoscaling_cpu_target
    scale_in_cooldown  = var.scale_in_cooldown_seconds
    scale_out_cooldown = var.scale_out_cooldown_seconds

    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}

resource "aws_appautoscaling_policy" "memory" {
  count = var.enable_autoscaling && contains(keys(local.scaling_policies), "memory") ? 1 : 0

  name               = "${module.naming.names["ecs-service-${var.service_key}"]}-memory"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  resource_id        = aws_appautoscaling_target.this[0].resource_id
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = var.autoscaling_memory_target
    scale_in_cooldown  = var.scale_in_cooldown_seconds
    scale_out_cooldown = var.scale_out_cooldown_seconds

    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageMemoryUtilization"
    }
  }
}

# Requests per target tracks demand more directly than CPU does for a web
# process that spends most of its time waiting on the database.
resource "aws_appautoscaling_policy" "requests" {
  count = var.enable_autoscaling && contains(keys(local.scaling_policies), "requests") ? 1 : 0

  name               = "${module.naming.names["ecs-service-${var.service_key}"]}-requests"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  resource_id        = aws_appautoscaling_target.this[0].resource_id
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = var.autoscaling_request_count_target
    scale_in_cooldown  = var.scale_in_cooldown_seconds
    scale_out_cooldown = var.scale_out_cooldown_seconds

    predefined_metric_specification {
      predefined_metric_type = "ALBRequestCountPerTarget"
      resource_label         = "${var.alb_arn_suffix}/${var.target_group_arn_suffix}"
    }
  }

  lifecycle {
    precondition {
      condition     = var.alb_arn_suffix != null && var.target_group_arn_suffix != null
      error_message = "alb_arn_suffix and target_group_arn_suffix are required when autoscaling_request_count_target is set."
    }
  }
}
