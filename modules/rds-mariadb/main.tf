# ---------------------------------------------------------------------------
# rds-mariadb
#
# Single-instance RDS MariaDB in the data tier. Credentials are supplied by
# the caller (typically from Secrets Manager).
# ---------------------------------------------------------------------------

module "naming" {
  source      = "../naming"
  client_name = var.client_name
  environment = var.environment

  resource_types = [
    "rds",
    "subnet-group-rds",
    "rds-sg",
    "pg-rds",
  ]
}

resource "aws_db_subnet_group" "this" {
  name        = module.naming.names["subnet-group-rds"]
  description = "Isolated data tier subnets for ${module.naming.names["rds"]}"
  subnet_ids  = var.subnet_ids

  tags = {
    Name = module.naming.names["subnet-group-rds"]
  }
}

resource "aws_security_group" "this" {
  # A prefix, not a fixed name: the replacement group is created before the old
  # one is destroyed, and two groups in a VPC cannot share a name.
  name_prefix = "${module.naming.names["rds-sg"]}-"
  description = "MariaDB access for ${module.naming.names["rds"]}"
  vpc_id      = var.vpc_id

  tags = {
    Name = module.naming.names["rds-sg"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "mysql" {
  for_each = { for index, security_group_id in var.ingress_security_group_ids : tostring(index) => security_group_id }

  security_group_id            = aws_security_group.this.id
  description                  = "MariaDB from ${each.value}"
  referenced_security_group_id = each.value
  from_port                    = var.port
  to_port                      = var.port
  ip_protocol                  = "tcp"
}

resource "aws_db_parameter_group" "this" {
  name_prefix = "${module.naming.names["pg-rds"]}-"
  family      = var.parameter_group_family
  description = "Instance parameters for ${module.naming.names["rds"]}"

  dynamic "parameter" {
    for_each = var.parameters

    content {
      name         = parameter.value.name
      value        = parameter.value.value
      apply_method = parameter.value.apply_method
    }
  }

  tags = {
    Name = module.naming.names["pg-rds"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_db_instance" "this" {
  identifier = module.naming.names["rds"]

  engine         = "mariadb"
  engine_version = var.engine_version
  instance_class = var.instance_class

  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = true
  kms_key_id            = var.kms_key_arn

  db_name  = var.database_name
  username = var.master_username
  password = var.master_password
  port     = var.port

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.this.id]
  parameter_group_name   = aws_db_parameter_group.this.name

  backup_retention_period   = var.backup_retention_period
  backup_window             = var.backup_window
  maintenance_window        = var.maintenance_window
  copy_tags_to_snapshot     = true
  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${module.naming.names["rds"]}-final"

  multi_az            = var.multi_az
  publicly_accessible = false
  apply_immediately   = var.apply_immediately

  enabled_cloudwatch_logs_exports = var.enabled_cloudwatch_logs_exports

  depends_on = [aws_cloudwatch_log_group.rds]

  tags = {
    Name = module.naming.names["rds"]
  }
}

resource "aws_cloudwatch_log_group" "rds" {
  for_each = var.cloudwatch_log_retention_in_days != null ? toset(var.enabled_cloudwatch_logs_exports) : toset([])

  name              = "/aws/rds/instance/${module.naming.names["rds"]}/${each.key}"
  retention_in_days = var.cloudwatch_log_retention_in_days

  tags = {
    Name = "${module.naming.names["rds"]}-${each.key}"
  }
}
