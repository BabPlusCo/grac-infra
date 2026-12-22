# ---------------------------------------------------------------------------
# ecs-cluster — shared Fargate cluster for GraspCore services.
# ---------------------------------------------------------------------------

module "naming" {
  source         = "../naming"
  client_name    = var.client_name
  environment    = var.environment
  resource_types = ["ecs", "log-ecs-exec"]
}

resource "aws_cloudwatch_log_group" "exec" {
  name              = module.naming.names["log-ecs-exec"]
  retention_in_days = var.log_retention_in_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_ecs_cluster" "this" {
  name = module.naming.names["ecs"]

  setting {
    name  = "containerInsights"
    value = var.container_insights
  }

  configuration {
    execute_command_configuration {
      kms_key_id = var.kms_key_arn
      logging    = "OVERRIDE"

      log_configuration {
        cloud_watch_encryption_enabled = true
        cloud_watch_log_group_name     = aws_cloudwatch_log_group.exec.name
      }
    }
  }

  tags = {
    Name = module.naming.names["ecs"]
  }
}

# Container Insights writes to this group and AWS creates it with no expiry
# (1 day in practice). Managed here so it follows the same retention as every
# other log group. Existing clusters need an import block (see the env main.tf).
resource "aws_cloudwatch_log_group" "insights" {
  count             = var.container_insights != "disabled" ? 1 : 0
  name              = "/aws/ecs/containerinsights/${aws_ecs_cluster.this.name}/performance"
  retention_in_days = var.log_retention_in_days
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = distinct([for strategy in var.capacity_provider_strategy : strategy.capacity_provider])

  dynamic "default_capacity_provider_strategy" {
    for_each = var.capacity_provider_strategy

    content {
      capacity_provider = default_capacity_provider_strategy.value.capacity_provider
      weight            = default_capacity_provider_strategy.value.weight
      base              = default_capacity_provider_strategy.value.base
    }
  }
}
