# ---------------------------------------------------------------------------
# GraspCore (grac) — prod environment (eu-central-1)
#
# Traffic: Internet -> WAF -> ALB -> ECS web (nginx + PHP, single app image)
# Workers: queue:work on Redis (same image)
# Scheduler: EventBridge -> schedule:run every minute (same image)
# Data: RDS MariaDB 10.11, ElastiCache Redis 7, S3 media
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {
  lifecycle {
    postcondition {
      condition     = self.account_id == var.account_id
      error_message = "Credentials belong to account ${self.account_id}, but this directory is configured for ${var.account_id}."
    }
  }
}

locals {
  modules_root = "../../modules"

  log_key_service_principals = [
    {
      service = "logs.${var.aws_region}.amazonaws.com"
      condition = {
        test     = "ArnLike"
        variable = "kms:EncryptionContext:aws:logs:arn"
        values   = ["arn:aws:logs:${var.aws_region}:${var.account_id}:log-group:*"]
      }
    },
    {
      service   = "delivery.logs.amazonaws.com"
      condition = null
    },
  ]

  db_egress_rules = [
    for cidr in module.vpc.data_subnet_cidrs : {
      description = "MariaDB to RDS data tier"
      cidr_ipv4   = cidr
      port        = 3306
    }
  ]

  redis_egress_rules = [
    for cidr in module.vpc.data_subnet_cidrs : {
      description = "Redis to ElastiCache data tier"
      cidr_ipv4   = cidr
      port        = 6379
    }
  ]

  public_app_url = coalesce(
    var.public_app_url_override,
    format("%s://%s", var.alb_certificate_arn != null ? "https" : "http", module.alb.dns_name),
  )

  public_app_hostname = var.public_app_url_override != null ? trimprefix(trimprefix(var.public_app_url_override, "https://"), "http://") : null

  public_app_hostnames = coalesce(
    var.public_app_hostnames,
    local.public_app_hostname != null ? [local.public_app_hostname] : [],
  )

  ecr_repository_defaults = {
    image_tag_mutability  = var.ecr_image_tag_mutability
    force_delete          = var.ecr_force_delete
    untagged_expiry_days  = var.ecr_untagged_expiry_days
    tagged_image_count    = var.ecr_tagged_image_count
    tagged_image_prefixes = var.ecr_tagged_image_prefixes
  }

  # Any distribution in this account. Naming the one distribution would create a
  # cycle: bucket and key -> distribution -> bucket.
  account_distributions_arn = "arn:aws:cloudfront::${var.account_id}:distribution/*"

  app_container_environment = merge({
    APP_NAME                = var.app_name
    APP_NAME_AR             = coalesce(var.app_name_ar, var.app_name)
    APP_ENV                 = "production" # Laravel guards destructive commands only under this name
    APP_DEBUG               = tostring(var.app_debug)
    APP_URL                 = local.public_app_url
    LOG_CHANNEL             = "stderr"
    DB_CONNECTION           = "mariadb"
    DB_HOST                 = module.rds.address
    DB_PORT                 = tostring(module.rds.port)
    DB_DATABASE             = var.db_database_name
    DB_USERNAME             = var.db_master_username
    MYSQL_ATTR_SSL_CA       = "/etc/ssl/certs/rds-global-bundle.pem" # baked into the image
    QUEUE_CONNECTION        = "redis"
    REDIS_QUEUE_RETRY_AFTER = tostring(var.queue_retry_after)
    CACHE_STORE             = "redis"
    SESSION_DRIVER          = "redis"
    SESSION_SECURE_COOKIE   = tostring(var.alb_certificate_arn != null) # a Secure cookie is never sent over plain HTTP
    BROADCAST_CONNECTION    = "log"
    FILESYSTEM_DISK         = "s3"
    MEDIA_DISK              = "s3"
    PRIVATE_DISK            = "s3_private"
    AWS_DEFAULT_REGION      = var.aws_region
    AWS_BUCKET              = module.s3.bucket_ids["media"]
    AWS_URL                 = module.cloudfront_media.base_url
    REDIS_CLIENT            = "phpredis"
    REDIS_HOST              = module.elasticache.primary_endpoint_address
    REDIS_PORT              = "6379"
    REDIS_SCHEME            = "tls"
    REDIS_TLS_VERIFY_PEER   = "true"
    UPLOAD_MAX_SIZE         = var.upload_max_size
    TRUSTED_PROXY_CIDR      = var.vpc_cidr
    MAIL_MAILER             = var.mail_mailer
    MAIL_FROM_ADDRESS       = var.mail_from_address
    MAIL_FROM_NAME          = var.app_name
    },
    var.ses_configuration_set != null ? { SES_CONFIGURATION_SET = var.ses_configuration_set } : {},
  )

  app_container_secrets = {
    APP_KEY        = aws_secretsmanager_secret.app_key.arn
    DB_PASSWORD    = module.secrets.secret_arns["db-master-password"]
    REDIS_PASSWORD = module.secrets.secret_arns["redis-auth"]
  }

  # Sending through SES uses the task role (no keys). Scoped to identities in
  # this account/region; the sandbox/production state is enforced by SES.
  ses_task_policy = {
    sid     = "SesSend"
    effect  = "Allow"
    actions = ["ses:SendEmail", "ses:SendRawEmail"]
    resources = [
      "arn:aws:ses:${var.aws_region}:${data.aws_caller_identity.current.account_id}:identity/*",
      # Needed once an identity has a default configuration set: SES then also checks this resource.
      "arn:aws:ses:${var.aws_region}:${data.aws_caller_identity.current.account_id}:configuration-set/*",
    ]
  }

  s3_task_policy = {
    sid    = "MediaBucketAccess"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:PutObjectAcl", # the SDK sends an ACL header on upload
      "s3:DeleteObject",
      "s3:ListBucket",
    ]
    resources = [
      module.s3.bucket_arns["media"],
      "${module.s3.bucket_arns["media"]}/*",
    ]
  }
  s3_kms_task_policy = {
    sid    = "MediaBucketKmsAccess"
    effect = "Allow"
    actions = [
      "kms:Decrypt",
      "kms:DescribeKey",
      "kms:Encrypt",
      "kms:GenerateDataKey",
    ]
    resources = [module.kms.key_arns["s3"]]
  }
}

# ---------------------------------------------------------------------------
# Encryption keys
# ---------------------------------------------------------------------------

module "kms" {
  source = "${local.modules_root}/kms"

  client_name = var.client_name
  environment = var.environment

  keys = {
    logs = {
      description             = "CloudWatch Logs and ECS Exec encryption"
      deletion_window_in_days = var.kms_deletion_window_in_days
      rotation_period_in_days = var.kms_rotation_period_in_days
      service_principals      = local.log_key_service_principals
    }
    rds = {
      description             = "RDS MariaDB storage encryption"
      deletion_window_in_days = var.kms_deletion_window_in_days
      rotation_period_in_days = var.kms_rotation_period_in_days
    }
    redis = {
      description             = "ElastiCache at-rest encryption"
      deletion_window_in_days = var.kms_deletion_window_in_days
      rotation_period_in_days = var.kms_rotation_period_in_days
    }
    secrets = {
      description             = "Secrets Manager entries"
      deletion_window_in_days = var.kms_deletion_window_in_days
      rotation_period_in_days = var.kms_rotation_period_in_days
    }
    ecr = {
      description             = "ECR image layer encryption"
      deletion_window_in_days = var.kms_deletion_window_in_days
      rotation_period_in_days = var.kms_rotation_period_in_days
    }
    s3 = {
      description             = "S3 media bucket encryption"
      deletion_window_in_days = var.kms_deletion_window_in_days
      rotation_period_in_days = var.kms_rotation_period_in_days
      # CloudFront decrypts media objects when it reads them from S3.
      service_principals = [{
        service = "cloudfront.amazonaws.com"
        condition = {
          test     = "ArnLike"
          variable = "aws:SourceArn"
          values   = [local.account_distributions_arn]
        }
      }]
    }
  }
}

# ---------------------------------------------------------------------------
# Secrets
# ---------------------------------------------------------------------------

module "secrets" {
  source = "${local.modules_root}/secrets"

  client_name = var.client_name
  environment = var.environment
  kms_key_arn = module.kms.key_arns["secrets"]

  secrets = {
    db-master-password = {
      description             = "RDS MariaDB master password"
      generate_password       = true
      password_length         = var.db_master_password_length
      special_characters      = "!#$%&*()-_=+[]{}<>:?"
      recovery_window_in_days = var.secret_recovery_window_in_days
    }
    redis-auth = {
      description             = "ElastiCache Redis AUTH token"
      generate_password       = true
      password_length         = var.redis_auth_token_length
      special                 = false
      recovery_window_in_days = var.secret_recovery_window_in_days
    }
  }
}

resource "random_id" "app_key" {
  byte_length = 32
}

module "naming_app_key" {
  source         = "${local.modules_root}/naming"
  client_name    = var.client_name
  environment    = var.environment
  resource_types = ["secret-app-key", "secret-database-url"]
}

resource "aws_secretsmanager_secret" "app_key" {
  name                    = module.naming_app_key.names["secret-app-key"]
  description             = "Laravel APP_KEY"
  kms_key_id              = module.kms.key_arns["secrets"]
  recovery_window_in_days = var.secret_recovery_window_in_days
}

resource "aws_secretsmanager_secret_version" "app_key" {
  secret_id     = aws_secretsmanager_secret.app_key.id
  secret_string = "base64:${random_id.app_key.b64_std}"

  lifecycle {
    ignore_changes = [secret_string]
  }
}

resource "aws_secretsmanager_secret" "database_url" {
  name                    = module.naming_app_key.names["secret-database-url"]
  description             = "MariaDB connection string (optional tooling)"
  kms_key_id              = module.kms.key_arns["secrets"]
  recovery_window_in_days = var.secret_recovery_window_in_days
}

# database_url version is written after RDS is created (see below).

# ---------------------------------------------------------------------------
# Network
# ---------------------------------------------------------------------------

module "vpc" {
  source = "${local.modules_root}/vpc"

  client_name = var.client_name
  environment = var.environment

  vpc_cidr                = var.vpc_cidr
  availability_zone_count = var.availability_zone_count
  public_subnet_cidrs     = var.public_subnet_cidrs
  app_subnet_cidrs        = var.app_subnet_cidrs
  data_subnet_cidrs       = var.data_subnet_cidrs
  nat_gateway_count       = var.nat_gateway_count

  interface_endpoint_services = var.interface_endpoint_services
  interface_endpoint_az_count = var.interface_endpoint_az_count

  flow_log_destination_type  = var.flow_log_destination_type
  flow_log_traffic_type      = var.flow_log_traffic_type
  flow_log_retention_in_days = var.log_retention_in_days
  flow_log_kms_key_arn       = module.kms.key_arns["logs"]
}

# ---------------------------------------------------------------------------
# Object storage
# ---------------------------------------------------------------------------

module "s3" {
  source = "${local.modules_root}/s3"

  client_name                 = var.client_name
  environment                 = var.environment
  bucket_name_suffix_strategy = var.bucket_name_suffix_strategy

  buckets = {
    alb-logs = {
      kms_key_arn        = null
      versioning_enabled = false
      force_destroy      = var.s3_force_destroy
      alb_log_delivery   = true
      lifecycle_rules = [{
        id              = "expire-access-logs"
        enabled         = true
        expiration_days = var.s3_log_expiration_days
      }]
    }
    media = {
      kms_key_arn        = module.kms.key_arns["s3"]
      versioning_enabled = true
      force_destroy      = var.s3_force_destroy
      cloudfront_oac_read = {
        distribution_arns = [local.account_distributions_arn]
        # Only public media. Private documents and imports live under "private/".
        path_patterns = ["organizations/*"]
      }
      lifecycle_rules = [{
        id                                     = "abort-incomplete-multipart"
        enabled                                = true
        abort_incomplete_multipart_upload_days = 7
      }]
    }
  }
}

# ---------------------------------------------------------------------------
# CloudFront — serves media (logos, media center) from the private bucket
# ---------------------------------------------------------------------------

module "cloudfront_media" {
  source = "${local.modules_root}/cloudfront-media"

  client_name         = var.client_name
  environment         = var.environment
  origin_domain_name  = module.s3.bucket_regional_domain_names["media"]
  price_class         = var.media_cdn_price_class
  aliases             = var.media_cdn_aliases
  acm_certificate_arn = var.media_cdn_certificate_arn
}

# ---------------------------------------------------------------------------
# CloudFront alarm (us-east-1) — optional until the SNS topic exists
# ---------------------------------------------------------------------------

module "cloudfront_alarms" {
  source = "${local.modules_root}/cloudfront-alarms"
  count  = var.cloudfront_alarm_sns_topic_arn != null ? 1 : 0

  providers = { aws = aws.us_east_1 }

  client_name     = var.client_name
  environment     = var.environment
  distribution_id = module.cloudfront_media.distribution_id
  sns_topic_arn   = var.cloudfront_alarm_sns_topic_arn
}

# ---------------------------------------------------------------------------
# Container registry — single app image
# ---------------------------------------------------------------------------

module "ecr" {
  source = "${local.modules_root}/ecr"

  client_name = var.client_name
  environment = var.environment
  kms_key_arn = module.kms.key_arns["ecr"]

  repositories = {
    app = local.ecr_repository_defaults
  }
}

# ---------------------------------------------------------------------------
# RDS MariaDB
# ---------------------------------------------------------------------------

module "rds" {
  source = "../../modules/rds-mariadb"

  client_name = var.client_name
  environment = var.environment

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.data_subnet_ids

  ingress_security_group_ids = []

  engine_version         = var.db_engine_version
  parameter_group_family = var.db_parameter_group_family
  database_name          = var.db_database_name
  master_username        = var.db_master_username
  master_password        = module.secrets.secret_values["db-master-password"]
  instance_class         = var.db_instance_class
  allocated_storage      = var.db_allocated_storage
  max_allocated_storage  = var.db_max_allocated_storage
  kms_key_arn            = module.kms.key_arns["rds"]
  multi_az               = var.db_multi_az

  backup_retention_period = var.db_backup_retention_period
  backup_window           = var.db_backup_window
  maintenance_window      = var.db_maintenance_window
  deletion_protection     = var.db_deletion_protection
  skip_final_snapshot     = var.db_skip_final_snapshot
  apply_immediately       = var.db_apply_immediately

  parameters                       = var.db_parameters
  enabled_cloudwatch_logs_exports  = var.db_enabled_cloudwatch_logs_exports
  cloudwatch_log_retention_in_days = length(var.db_enabled_cloudwatch_logs_exports) > 0 ? var.log_retention_in_days : null
}

resource "aws_secretsmanager_secret_version" "database_url" {
  secret_id = aws_secretsmanager_secret.database_url.id

  secret_string = format(
    "mysql://%s:%s@%s:%s/%s",
    urlencode(var.db_master_username),
    urlencode(module.secrets.secret_values["db-master-password"]),
    module.rds.address,
    module.rds.port,
    var.db_database_name,
  )

  lifecycle {
    ignore_changes = [secret_string]
  }
}

# ---------------------------------------------------------------------------
# ECS cluster
# ---------------------------------------------------------------------------

module "ecs_cluster" {
  source = "${local.modules_root}/ecs-cluster"

  client_name = var.client_name
  environment = var.environment

  kms_key_arn                = module.kms.key_arns["logs"]
  log_retention_in_days      = var.log_retention_in_days
  container_insights         = var.ecs_container_insights
  capacity_provider_strategy = var.ecs_capacity_provider_strategy
}

# ---------------------------------------------------------------------------
# WAF
# ---------------------------------------------------------------------------

module "waf" {
  source = "${local.modules_root}/waf"
  count  = var.waf_enabled ? 1 : 0

  client_name = var.client_name
  environment = var.environment
  scope       = "REGIONAL"

  default_action        = var.waf_default_action
  managed_rule_groups   = var.waf_managed_rule_groups
  rate_limit            = var.waf_rate_limit
  rate_limit_count_only = var.waf_rate_limit_count_only
  rate_limit_priority   = var.waf_rate_limit_priority
  blocked_ip_addresses  = var.waf_blocked_ip_addresses
  allowed_ip_addresses  = var.waf_allowed_ip_addresses
  redacted_log_fields   = var.waf_redacted_log_fields

  log_retention_in_days = var.log_retention_in_days
  log_kms_key_arn       = module.kms.key_arns["logs"]
}

# ---------------------------------------------------------------------------
# ALB
# ---------------------------------------------------------------------------

module "alb" {
  source = "${local.modules_root}/alb"

  client_name = var.client_name
  environment = var.environment

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.public_subnet_ids
  internal   = false

  https_ingress_cidr_blocks = var.alb_https_ingress_cidr_blocks
  http_ingress_cidr_blocks  = var.alb_http_ingress_cidr_blocks

  target_port        = 80
  target_protocol    = "HTTP"
  egress_cidr_blocks = module.vpc.app_subnet_cidrs

  certificate_arn             = var.alb_certificate_arn
  additional_certificate_arns = var.alb_additional_certificate_arns
  ssl_policy                  = var.alb_ssl_policy

  allowed_host_headers = local.public_app_hostnames
  app_root_redirect    = var.alb_app_root_redirect

  idle_timeout               = var.alb_idle_timeout
  deregistration_delay       = var.alb_deregistration_delay
  enable_deletion_protection = var.alb_deletion_protection
  health_check               = var.alb_health_check

  access_logs_bucket = module.s3.bucket_ids["alb-logs"]
  access_logs_prefix = "alb"

  associate_web_acl = var.waf_enabled
  web_acl_arn       = var.waf_enabled ? module.waf[0].web_acl_arn : null
}

# ---------------------------------------------------------------------------
# ECS services — web + worker (same image, different command)
# ---------------------------------------------------------------------------

module "ecs_web" {
  source = "${local.modules_root}/ecs-service"

  client_name = var.client_name
  environment = var.environment
  service_key = "web"

  cluster_id         = module.ecs_cluster.cluster_id
  cluster_name       = module.ecs_cluster.cluster_name
  exec_log_group_arn = module.ecs_cluster.exec_log_group_arn

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.app_subnet_ids

  alb_security_group_id = module.alb.security_group_id
  register_with_alb     = true
  target_group_arn      = module.alb.target_group_arn

  additional_egress_cidr_rules = concat(local.db_egress_rules, local.redis_egress_rules)
  https_egress_cidr_blocks     = var.https_egress_cidr_blocks

  container_name   = "app"
  container_image  = "${module.ecr.repository_urls["app"]}:${var.app_image_tag}"
  aws_profile      = var.aws_profile
  container_port   = 80
  task_cpu         = var.task_cpu
  task_memory      = var.task_memory
  cpu_architecture = var.cpu_architecture

  environment_variables = local.app_container_environment
  secrets               = local.app_container_secrets

  readonly_root_filesystem = false
  tmpfs_size_mib           = 0

  desired_count                      = var.ecs_web_desired_count
  min_capacity                       = var.ecs_web_min_capacity
  max_capacity                       = var.ecs_web_max_capacity
  deployment_minimum_healthy_percent = var.ecs_deployment_minimum_healthy_percent
  deployment_maximum_percent         = var.ecs_deployment_maximum_percent
  health_check_grace_period_seconds  = var.ecs_health_check_grace_period_seconds
  enable_execute_command             = var.ecs_enable_execute_command
  wait_for_steady_state              = var.ecs_wait_for_steady_state
  capacity_provider_strategy         = var.ecs_capacity_provider_strategy

  enable_autoscaling         = true
  autoscaling_cpu_target     = var.ecs_autoscaling_cpu_target
  autoscaling_memory_target  = null
  scale_in_cooldown_seconds  = var.ecs_scale_in_cooldown_seconds
  scale_out_cooldown_seconds = var.ecs_scale_out_cooldown_seconds

  kms_key_arn            = module.kms.key_arns["logs"]
  secrets_kms_key_arns   = [module.kms.key_arns["secrets"]]
  log_retention_in_days  = var.log_retention_in_days
  ecr_repository_arns    = [module.ecr.repository_arns["app"]]
  task_policy_statements = concat([local.s3_task_policy, local.s3_kms_task_policy], var.mail_mailer == "ses" ? [local.ses_task_policy] : [])

  pipeline_managed_deployment = true
}

module "ecs_worker" {
  source = "${local.modules_root}/ecs-service"

  client_name = var.client_name
  environment = var.environment
  service_key = "worker"

  cluster_id         = module.ecs_cluster.cluster_id
  cluster_name       = module.ecs_cluster.cluster_name
  exec_log_group_arn = module.ecs_cluster.exec_log_group_arn

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.app_subnet_ids

  additional_egress_cidr_rules = concat(local.db_egress_rules, local.redis_egress_rules)
  https_egress_cidr_blocks     = var.https_egress_cidr_blocks

  container_name    = "app"
  container_image   = "${module.ecr.repository_urls["app"]}:${var.app_image_tag}"
  aws_profile       = var.aws_profile
  container_port    = 80
  container_command = var.worker_queue_command
  task_cpu          = var.task_cpu
  task_memory       = var.task_memory
  cpu_architecture  = var.cpu_architecture

  environment_variables = local.app_container_environment
  secrets               = local.app_container_secrets

  readonly_root_filesystem = var.ecs_readonly_root_filesystem
  tmpfs_size_mib           = var.ecs_tmpfs_size_mib

  desired_count                      = var.ecs_worker_desired_count
  min_capacity                       = var.ecs_worker_min_capacity
  max_capacity                       = var.ecs_worker_max_capacity
  deployment_minimum_healthy_percent = var.ecs_deployment_minimum_healthy_percent
  deployment_maximum_percent         = var.ecs_deployment_maximum_percent
  health_check_grace_period_seconds  = 0
  enable_execute_command             = var.ecs_enable_execute_command
  wait_for_steady_state              = var.ecs_wait_for_steady_state
  capacity_provider_strategy         = var.ecs_capacity_provider_strategy

  enable_autoscaling         = true
  autoscaling_cpu_target     = var.ecs_autoscaling_cpu_target
  autoscaling_memory_target  = null
  scale_in_cooldown_seconds  = var.ecs_scale_in_cooldown_seconds
  scale_out_cooldown_seconds = var.ecs_scale_out_cooldown_seconds

  kms_key_arn            = module.kms.key_arns["logs"]
  secrets_kms_key_arns   = [module.kms.key_arns["secrets"]]
  log_retention_in_days  = var.log_retention_in_days
  ecr_repository_arns    = [module.ecr.repository_arns["app"]]
  task_policy_statements = concat([local.s3_task_policy, local.s3_kms_task_policy], var.mail_mailer == "ses" ? [local.ses_task_policy] : [])

  pipeline_managed_deployment = true
}

# ---------------------------------------------------------------------------
# ElastiCache Redis
# ---------------------------------------------------------------------------

module "elasticache" {
  source = "${local.modules_root}/elasticache"

  client_name = var.client_name
  environment = var.environment

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.data_subnet_ids

  ingress_security_group_ids = [
    module.ecs_web.security_group_id,
    module.ecs_worker.security_group_id,
  ]

  engine_version         = var.redis_engine_version
  parameter_group_family = var.redis_parameter_group_family
  node_type              = var.redis_node_type
  num_cache_clusters     = var.redis_num_cache_clusters

  automatic_failover_enabled = var.redis_automatic_failover_enabled
  multi_az_enabled           = var.redis_multi_az_enabled

  auth_token      = module.secrets.secret_values["redis-auth"]
  kms_key_arn     = module.kms.key_arns["redis"]
  log_kms_key_arn = module.kms.key_arns["logs"]

  snapshot_retention_limit   = var.redis_snapshot_retention_limit
  snapshot_window            = var.redis_snapshot_window
  maintenance_window         = var.redis_maintenance_window
  apply_immediately          = var.redis_apply_immediately
  auto_minor_version_upgrade = var.redis_auto_minor_version_upgrade

  log_retention_in_days = var.log_retention_in_days
  parameters            = var.redis_parameters
}

# ---------------------------------------------------------------------------
# Cross-service security group rules
# ---------------------------------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "rds_from_app" {
  for_each = {
    web    = module.ecs_web.security_group_id
    worker = module.ecs_worker.security_group_id
  }

  security_group_id            = module.rds.security_group_id
  description                  = "MariaDB from ${each.key} tasks"
  referenced_security_group_id = each.value
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
}

# ---------------------------------------------------------------------------
# Laravel scheduler — EventBridge -> ECS RunTask
# ---------------------------------------------------------------------------

module "scheduler" {
  source = "../../modules/scheduler"

  client_name = var.client_name
  environment = var.environment
  enabled     = var.scheduler_enabled

  ecs_cluster_arn = module.ecs_cluster.cluster_arn
  vpc_id          = module.vpc.vpc_id
  subnet_ids      = module.vpc.app_subnet_ids

  container_name   = "app"
  container_image  = "${module.ecr.repository_urls["app"]}:${var.app_image_tag}"
  aws_profile      = var.aws_profile
  task_cpu         = var.task_cpu
  task_memory      = var.task_memory
  cpu_architecture = var.cpu_architecture

  environment_variables = local.app_container_environment
  secrets               = local.app_container_secrets

  readonly_root_filesystem = var.ecs_readonly_root_filesystem
  tmpfs_size_mib           = var.ecs_tmpfs_size_mib

  additional_egress_cidr_rules = concat(local.db_egress_rules, local.redis_egress_rules)
  https_egress_cidr_blocks     = var.https_egress_cidr_blocks

  kms_key_arn            = module.kms.key_arns["logs"]
  secrets_kms_key_arns   = [module.kms.key_arns["secrets"]]
  log_retention_in_days  = var.log_retention_in_days
  ecr_repository_arns    = [module.ecr.repository_arns["app"]]
  task_policy_statements = concat([local.s3_task_policy, local.s3_kms_task_policy], var.mail_mailer == "ses" ? [local.ses_task_policy] : [])
}

# Scheduler SG is created by module.scheduler; separate rules avoid for_each
# keys that depend on apply-time IDs (OpenTofu cannot plan compact() lists).
resource "aws_vpc_security_group_ingress_rule" "rds_from_scheduler" {
  count = var.scheduler_enabled ? 1 : 0

  security_group_id            = module.rds.security_group_id
  description                  = "MariaDB from scheduler tasks"
  referenced_security_group_id = module.scheduler.security_group_id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "redis_from_scheduler" {
  count = var.scheduler_enabled ? 1 : 0

  security_group_id            = module.elasticache.security_group_id
  description                  = "Redis from scheduler tasks"
  referenced_security_group_id = module.scheduler.security_group_id
  from_port                    = module.elasticache.port
  to_port                      = module.elasticache.port
  ip_protocol                  = "tcp"
}

# ---------------------------------------------------------------------------
# CI/CD pipeline (optional until CodeConnections is configured)
# ---------------------------------------------------------------------------

module "pipeline" {
  source = "${local.modules_root}/pipeline"
  count  = var.pipeline_enabled ? 1 : 0

  client_name = var.client_name
  environment = var.environment

  source_connection_arn = var.pipeline_source_connection_arn
  source_repository_id  = var.pipeline_source_repository_id
  source_branch         = var.pipeline_source_branch
  buildspec_path        = var.pipeline_buildspec_path

  manual_approval_enabled = var.pipeline_manual_approval
  approval_sns_topic_arn  = var.alarm_sns_topic_arn

  ecs_cluster_name = module.ecs_cluster.cluster_name
  ecs_cluster_arn  = module.ecs_cluster.cluster_arn

  ecr_repository_arns = [module.ecr.repository_arns["app"]]

  ecs_service_arns = [
    module.ecs_web.service_arn,
    module.ecs_worker.service_arn,
  ]

  pass_role_arns = compact([
    module.ecs_web.task_role_arn,
    module.ecs_web.execution_role_arn,
    module.ecs_worker.task_role_arn,
    module.ecs_worker.execution_role_arn,
    module.scheduler.task_role_arn,
    module.scheduler.execution_role_arn,
  ])

  extra_environment_variables = {
    ECR_REPOSITORY_APP            = module.ecr.repository_names["app"]
    ECS_SERVICE_WEB               = module.ecs_web.service_name
    ECS_SERVICE_WORKER            = module.ecs_worker.service_name
    CONTAINER_NAME_APP            = "app"
    ECS_SUBNETS                   = join(",", module.vpc.app_subnet_ids)
    ECS_SECURITY_GROUP_APP        = module.ecs_web.security_group_id
    ECS_TASK_DEF_FAMILY_APP       = module.ecs_web.task_definition_family
    ECS_TASK_DEF_FAMILY_WORKER    = module.ecs_worker.task_definition_family
    ECS_TASK_DEF_FAMILY_SCHEDULER = var.scheduler_enabled ? module.scheduler.task_definition_family : ""
  }

  build_compute_type            = var.pipeline_build_compute_type
  build_image                   = var.pipeline_build_image
  build_timeout_minutes         = var.pipeline_build_timeout_minutes
  kms_key_arn                   = module.kms.key_arns["logs"]
  log_retention_in_days         = var.log_retention_in_days
  artifact_bucket_force_destroy = var.s3_force_destroy
}

# ---------------------------------------------------------------------------
# Observability (optional until SNS topic exists)
# ---------------------------------------------------------------------------

module "observability" {
  source = "${local.modules_root}/observability"
  count  = var.alarm_sns_topic_arn != null ? 1 : 0

  client_name = var.client_name
  environment = var.environment
  aws_region  = var.aws_region

  sns_topic_arn       = var.alarm_sns_topic_arn
  ses_alarms_enabled  = var.mail_mailer == "ses"
  scheduler_rule_name = module.scheduler.rule_name

  alb_arn_suffix             = module.alb.arn_suffix
  target_group_arn_suffix    = module.alb.target_group_arn_suffix
  ecs_cluster_name           = module.ecs_cluster.cluster_name
  ecs_web_service_name       = module.ecs_web.service_name
  ecs_worker_service_name    = module.ecs_worker.service_name
  ecs_web_min_capacity       = var.ecs_web_min_capacity
  ecs_worker_min_capacity    = var.ecs_worker_min_capacity
  rds_instance_identifier    = module.rds.instance_identifier
  redis_replication_group_id = module.elasticache.replication_group_id
  waf_web_acl_name           = var.waf_enabled ? module.waf[0].web_acl_name : null
  pipeline_name              = try(module.pipeline[0].pipeline_name, null)

  # db.t4g.medium allows roughly 300 connections; warn before that.
  rds_connections_threshold = 220
}

# One-time adoption of the group AWS created for Container Insights.
import {
  to = module.ecs_cluster.aws_cloudwatch_log_group.insights[0]
  id = "/aws/ecs/containerinsights/ecs-graspcore-prod/performance"
}
