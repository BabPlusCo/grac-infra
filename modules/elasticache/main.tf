# ---------------------------------------------------------------------------
# elasticache
#
# Redis replication group in the isolated data tier, with encryption in transit
# and at rest and an AUTH token sourced from Secrets Manager.
#
# Encryption is not configurable: an unauthenticated, unencrypted Redis
# reachable from the application tier is a credential store anyone on the
# network can read.
# ---------------------------------------------------------------------------

module "naming" {
  source      = "../naming"
  client_name = var.client_name
  environment = var.environment

  resource_types = [
    "redis",
    "subnet-group-redis",
    "redis-sg",
    "pg-redis",
    "log-redis-slow",
    "log-redis-engine",
  ]
}

resource "aws_elasticache_subnet_group" "this" {
  name        = module.naming.names["subnet-group-redis"]
  description = "Isolated data tier subnets for ${module.naming.names["redis"]}"
  subnet_ids  = var.subnet_ids

  tags = {
    Name = module.naming.names["subnet-group-redis"]
  }
}

resource "aws_security_group" "this" {
  name        = module.naming.names["redis-sg"]
  description = "Redis access for ${module.naming.names["redis"]}"
  vpc_id      = var.vpc_id

  tags = {
    Name = module.naming.names["redis-sg"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Keyed by index, not by the security group ID itself: on a fresh apply the ID
# is a not-yet-created resource's computed attribute, unknown at plan time.
# toset() over a list containing an unknown value leaves OpenTofu unable to
# determine the for_each key set. An index is always known regardless.
resource "aws_vpc_security_group_ingress_rule" "redis" {
  for_each = { for index, security_group_id in var.ingress_security_group_ids : tostring(index) => security_group_id }

  security_group_id            = aws_security_group.this.id
  description                  = "Redis from ${each.value}"
  referenced_security_group_id = each.value
  from_port                    = var.port
  to_port                      = var.port
  ip_protocol                  = "tcp"
}

# No egress rules: cache nodes do not initiate outbound connections.

resource "aws_elasticache_parameter_group" "this" {
  name        = module.naming.names["pg-redis"]
  family      = var.parameter_group_family
  description = "Engine parameters for ${module.naming.names["redis"]}"

  dynamic "parameter" {
    for_each = var.parameters

    content {
      name  = parameter.value.name
      value = parameter.value.value
    }
  }

  tags = {
    Name = module.naming.names["pg-redis"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Deliberately not var.kms_key_arn: CloudWatch Logs does not use KMS grants
# the way ElastiCache itself does for at-rest encryption. It requires an
# explicit resource-policy statement on the key permitting the logs.<region>
# service principal - the kms module only puts that statement on the "logs"
# key, so log_kms_key_arn must point there, not at this cache's own key.
resource "aws_cloudwatch_log_group" "slow" {
  name              = module.naming.names["log-redis-slow"]
  retention_in_days = var.log_retention_in_days
  kms_key_id        = var.log_kms_key_arn
}

resource "aws_cloudwatch_log_group" "engine" {
  name              = module.naming.names["log-redis-engine"]
  retention_in_days = var.log_retention_in_days
  kms_key_id        = var.log_kms_key_arn
}

resource "aws_elasticache_replication_group" "this" {
  replication_group_id = module.naming.names["redis"]
  description          = "Session and cache store for ${module.naming.names["redis"]}"

  engine               = "redis"
  engine_version       = var.engine_version
  node_type            = var.node_type
  num_cache_clusters   = var.num_cache_clusters
  parameter_group_name = aws_elasticache_parameter_group.this.name
  port                 = var.port

  subnet_group_name  = aws_elasticache_subnet_group.this.name
  security_group_ids = [aws_security_group.this.id]

  # A single node cannot fail over to anything, so both flags are gated on
  # having a replica rather than trusting the caller to keep them consistent.
  automatic_failover_enabled = var.num_cache_clusters > 1 && var.automatic_failover_enabled
  multi_az_enabled           = var.num_cache_clusters > 1 && var.automatic_failover_enabled && var.multi_az_enabled

  # AWS FSBP ElastiCache.4 and ElastiCache.5.
  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  kms_key_id                 = var.kms_key_arn
  auth_token                 = var.auth_token
  auth_token_update_strategy = "ROTATE"

  snapshot_retention_limit = var.snapshot_retention_limit
  snapshot_window          = var.snapshot_retention_limit > 0 ? var.snapshot_window : null
  maintenance_window       = var.maintenance_window

  apply_immediately          = var.apply_immediately
  auto_minor_version_upgrade = var.auto_minor_version_upgrade

  log_delivery_configuration {
    destination      = aws_cloudwatch_log_group.slow.name
    destination_type = "cloudwatch-logs"
    log_format       = "json"
    log_type         = "slow-log"
  }

  log_delivery_configuration {
    destination      = aws_cloudwatch_log_group.engine.name
    destination_type = "cloudwatch-logs"
    log_format       = "json"
    log_type         = "engine-log"
  }

  tags = {
    Name = module.naming.names["redis"]
  }

  lifecycle {
    # The token is rotated through the secrets module and the ROTATE strategy,
    # not by an apply reverting it to whatever state last recorded.
    ignore_changes = [auth_token]
  }
}
