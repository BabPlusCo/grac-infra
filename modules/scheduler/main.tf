# ---------------------------------------------------------------------------
# scheduler
#
# EventBridge rule → one-off Fargate task every minute running
# php artisan schedule:run. Own task definition, log group, and security
# group (same image as web/worker; command baked into the task definition).
# ---------------------------------------------------------------------------

module "naming" {
  source      = "../naming"
  client_name = var.client_name
  environment = var.environment

  resource_types = [
    "eventbridge-scheduler",
    "role-eventbridge-ecs",
    "ecs-task-scheduler",
    "log-ecs-scheduler",
    "ecs-sg-scheduler",
    "role-ecs-execution-scheduler",
    "role-ecs-task-scheduler",
  ]
}

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

data "aws_partition" "current" {}

locals {
  task_definition_family = module.naming.names["ecs-task-scheduler"]
  task_definition_arn    = "arn:aws:ecs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:task-definition/${local.task_definition_family}"

  secret_arns = distinct([
    for value in values(var.secrets) :
    join(":", slice(split(":", value), 0, 7))
  ])
}

# ---------------------------------------------------------------------------
# Networking
# ---------------------------------------------------------------------------

resource "aws_security_group" "scheduler" {
  count = var.enabled ? 1 : 0

  name        = module.naming.names["ecs-sg-scheduler"]
  description = "Scheduler tasks for ${local.task_definition_family}"
  vpc_id      = var.vpc_id

  tags = {
    Name = module.naming.names["ecs-sg-scheduler"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "https" {
  for_each = var.enabled ? toset(var.https_egress_cidr_blocks) : toset([])

  security_group_id = aws_security_group.scheduler[0].id
  description       = "HTTPS to ${each.value}"
  cidr_ipv4         = each.value
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "additional_cidr" {
  for_each = var.enabled ? { for rule in var.additional_egress_cidr_rules : "${rule.cidr_ipv4}-${rule.port}" => rule } : {}

  security_group_id = aws_security_group.scheduler[0].id
  description       = each.value.description
  cidr_ipv4         = each.value.cidr_ipv4
  from_port         = each.value.port
  to_port           = each.value.port
  ip_protocol       = "tcp"
}

# ---------------------------------------------------------------------------
# IAM: execution + task roles
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "task_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:ecs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}

resource "aws_iam_role" "execution" {
  count = var.enabled ? 1 : 0

  name               = module.naming.names["role-ecs-execution-scheduler"]
  description        = "Pulls the image, reads secrets and writes logs for ${local.task_definition_family}"
  assume_role_policy = data.aws_iam_policy_document.task_assume_role.json
}

data "aws_iam_policy_document" "execution" {
  count = var.enabled ? 1 : 0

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
    sid    = "WriteSchedulerLogs"
    effect = "Allow"

    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]

    resources = ["${aws_cloudwatch_log_group.scheduler[count.index].arn}:*"]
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

  statement {
    sid       = "DecryptTaskSecretsAndLogs"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = distinct(concat([var.kms_key_arn], var.secrets_kms_key_arns))
  }
}

resource "aws_iam_role_policy" "execution" {
  count = var.enabled ? 1 : 0

  name   = module.naming.names["role-ecs-execution-scheduler"]
  role   = aws_iam_role.execution[0].id
  policy = data.aws_iam_policy_document.execution[0].json
}

resource "aws_iam_role" "task" {
  count = var.enabled ? 1 : 0

  name               = module.naming.names["role-ecs-task-scheduler"]
  description        = "Runtime permissions for scheduler tasks"
  assume_role_policy = data.aws_iam_policy_document.task_assume_role.json
}

data "aws_iam_policy_document" "task" {
  count = var.enabled ? 1 : 0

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
  count = var.enabled ? 1 : 0

  name   = module.naming.names["role-ecs-task-scheduler"]
  role   = aws_iam_role.task[0].id
  policy = data.aws_iam_policy_document.task[0].json
}

# ---------------------------------------------------------------------------
# Task definition (pipeline updates the image on the family after deploys)
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "scheduler" {
  count = var.enabled ? 1 : 0

  name              = module.naming.names["log-ecs-scheduler"]
  retention_in_days = var.log_retention_in_days
  kms_key_id        = var.kms_key_arn
}

resource "terraform_data" "platform" {
  count = var.enabled ? 1 : 0

  input = {
    environment_variables    = var.environment_variables
    secrets                  = var.secrets
    container_command        = var.container_command
    readonly_root_filesystem = var.readonly_root_filesystem
    tmpfs_size_mib           = var.tmpfs_size_mib
  }
}

data "external" "resolved_container_image" {
  count = var.enabled ? 1 : 0

  program = ["${path.module}/scripts/resolve_container_image.sh"]

  query = {
    family         = local.task_definition_family
    container_name = var.container_name
    fallback_image = var.container_image
    region         = data.aws_region.current.region
    profile        = coalesce(var.aws_profile, "")
  }
}

locals {
  scheduler_log_group_name = coalesce(
    one(aws_cloudwatch_log_group.scheduler[*].name),
    module.naming.names["log-ecs-scheduler"],
  )

  resolved_container_image = var.enabled ? data.external.resolved_container_image[0].result.image : var.container_image

  container_definitions = jsonencode([
    {
      name      = var.container_name
      image     = local.resolved_container_image
      essential = true
      command   = var.container_command

      portMappings = [{
        name          = var.container_name
        containerPort = 80
        hostPort      = 80
        protocol      = "tcp"
        appProtocol   = "http"
      }]

      environment = [
        for name, value in var.environment_variables : {
          name  = name
          value = value
        }
      ]

      secrets = [
        for name, arn in var.secrets : {
          name      = name
          valueFrom = arn
        }
      ]

      readonlyRootFilesystem = var.readonly_root_filesystem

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
          awslogs-group         = local.scheduler_log_group_name
          awslogs-region        = data.aws_region.current.region
          awslogs-stream-prefix = var.container_name
        }
      }
    }
  ])
}

resource "aws_ecs_task_definition" "scheduler" {
  count = var.enabled ? 1 : 0

  family                   = local.task_definition_family
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.execution[0].arn
  task_role_arn            = aws_iam_role.task[0].arn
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
    Name = local.task_definition_family
  }
}

# ---------------------------------------------------------------------------
# EventBridge → ECS RunTask
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "eventbridge_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "eventbridge_ecs" {
  count = var.enabled ? 1 : 0

  name               = module.naming.names["role-eventbridge-ecs"]
  assume_role_policy = data.aws_iam_policy_document.eventbridge_assume.json
}

data "aws_iam_policy_document" "eventbridge_ecs" {
  count = var.enabled ? 1 : 0

  statement {
    effect = "Allow"

    actions = [
      "ecs:RunTask",
    ]

    resources = [
      "${local.task_definition_arn}:*",
    ]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [var.ecs_cluster_arn]
    }
  }

  statement {
    effect = "Allow"

    actions = [
      "iam:PassRole",
    ]

    resources = [
      aws_iam_role.execution[0].arn,
      aws_iam_role.task[0].arn,
    ]
  }
}

resource "aws_iam_role_policy" "eventbridge_ecs" {
  count = var.enabled ? 1 : 0

  name   = "run-scheduler-task"
  role   = aws_iam_role.eventbridge_ecs[0].id
  policy = data.aws_iam_policy_document.eventbridge_ecs[0].json
}

resource "aws_cloudwatch_event_rule" "scheduler" {
  count = var.enabled ? 1 : 0

  name                = module.naming.names["eventbridge-scheduler"]
  description         = "Laravel schedule:run every minute for ${var.client_name}-${var.environment}"
  schedule_expression = var.schedule_expression
}

resource "aws_cloudwatch_event_target" "scheduler" {
  count = var.enabled ? 1 : 0

  rule      = aws_cloudwatch_event_rule.scheduler[0].name
  target_id = "ecs-scheduler"
  arn       = var.ecs_cluster_arn
  role_arn  = aws_iam_role.eventbridge_ecs[0].arn

  ecs_target {
    task_definition_arn = local.task_definition_arn
    launch_type         = "FARGATE"
    platform_version    = "LATEST"
    task_count          = 1
    propagate_tags      = "TASK_DEFINITION"

    network_configuration {
      subnets          = var.subnet_ids
      security_groups  = [aws_security_group.scheduler[0].id]
      assign_public_ip = false
    }
  }
}
