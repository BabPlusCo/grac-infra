# ---------------------------------------------------------------------------
# Variable declarations — values in terraform.tfvars
# ---------------------------------------------------------------------------

variable "client_name" {
  description = "Short lowercase identifier for AWS resource names."
  type        = string
}

variable "client_tag" {
  description = "Display name for the Client tag."
  type        = string
}

variable "environment" { type = string }

variable "project" { type = string }

variable "aws_apn_id" {
  description = "AWS Partner Network identifier, applied as the aws-apn-id tag to every resource the provider creates."
  type        = string
}

variable "account_id" {
  type = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "deployment_role_name" {
  type    = string
  default = null
}

variable "aws_region" { type = string }

variable "aws_profile" {
  description = "AWS CLI profile for this environment (convention: graspcore-<env>, e.g. graspcore-dev, graspcore-prod)."
  type        = string
  default     = null
}

# KMS
variable "kms_deletion_window_in_days" { type = number }
variable "kms_rotation_period_in_days" { type = number }

# VPC
variable "vpc_cidr" { type = string }
variable "availability_zone_count" { type = number }
variable "public_subnet_cidrs" { type = list(string) }
variable "app_subnet_cidrs" { type = list(string) }
variable "data_subnet_cidrs" { type = list(string) }
variable "nat_gateway_count" { type = number }
variable "interface_endpoint_services" { type = list(string) }
variable "interface_endpoint_az_count" {
  type    = number
  default = null
}
variable "flow_log_destination_type" { type = string }
variable "flow_log_traffic_type" { type = string }
variable "log_retention_in_days" { type = number }
variable "https_egress_cidr_blocks" { type = list(string) }

# S3
variable "bucket_name_suffix_strategy" { type = string }
variable "s3_force_destroy" { type = bool }
variable "s3_log_expiration_days" { type = number }

# Secrets
variable "secret_recovery_window_in_days" { type = number }
variable "db_master_password_length" { type = number }
variable "redis_auth_token_length" { type = number }

# RDS MariaDB
variable "db_engine_version" { type = string }
variable "db_parameter_group_family" { type = string }
variable "db_database_name" { type = string }
variable "db_master_username" { type = string }
variable "db_instance_class" { type = string }
variable "db_allocated_storage" { type = number }
variable "db_max_allocated_storage" { type = number }
variable "db_backup_retention_period" { type = number }
variable "db_backup_window" { type = string }
variable "db_maintenance_window" { type = string }
variable "db_deletion_protection" { type = bool }
variable "db_skip_final_snapshot" { type = bool }
variable "db_apply_immediately" { type = bool }
variable "db_multi_az" { type = bool }
variable "db_enabled_cloudwatch_logs_exports" {
  type    = list(string)
  default = []
}
variable "db_parameters" {
  description = "MariaDB parameter group settings (e.g. slow_query_log for slowquery export)."
  type = list(object({
    name         = string
    value        = string
    apply_method = optional(string, "immediate")
  }))
  default = []
}

# Redis
variable "redis_engine_version" { type = string }
variable "redis_parameter_group_family" { type = string }
variable "redis_node_type" { type = string }
variable "redis_num_cache_clusters" { type = number }
variable "redis_automatic_failover_enabled" { type = bool }
variable "redis_multi_az_enabled" { type = bool }
variable "redis_snapshot_retention_limit" { type = number }
variable "redis_snapshot_window" { type = string }
variable "redis_maintenance_window" { type = string }
variable "redis_apply_immediately" { type = bool }
variable "redis_auto_minor_version_upgrade" { type = bool }

variable "redis_parameters" {
  description = "Redis engine parameters."
  type = list(object({
    name  = string
    value = string
  }))
}

# ECR
variable "ecr_image_tag_mutability" { type = string }
variable "ecr_force_delete" { type = bool }
variable "ecr_untagged_expiry_days" { type = number }
variable "ecr_tagged_image_count" { type = number }
variable "ecr_tagged_image_prefixes" { type = list(string) }
variable "app_image_tag" { type = string }

# ALB — certificate null until ACM is ready (HTTP on port 80)
variable "alb_certificate_arn" {
  type    = string
  default = null
}
variable "alb_additional_certificate_arns" {
  description = "Extra ACM certs on the HTTPS listener (e.g. an app hostname when the primary cert is for the apex)."
  type        = list(string)
  default     = []
}
variable "alb_ssl_policy" { type = string }
variable "alb_idle_timeout" { type = number }
variable "alb_deregistration_delay" { type = number }
variable "alb_deletion_protection" { type = bool }
variable "alb_https_ingress_cidr_blocks" { type = list(string) }
variable "alb_http_ingress_cidr_blocks" { type = list(string) }
variable "alb_health_check" { type = any }
variable "alb_app_root_redirect" {
  description = "Optional ALB redirect: app host + path / → apex (prod legacy VPS behaviour)."
  type = object({
    source_host_header   = string
    destination_hostname = string
    status_code          = optional(string, "HTTP_302")
  })
  default = null
}

# App URL — null uses ALB DNS until custom domain is ready
variable "public_app_url_override" {
  type    = string
  default = null
}
variable "public_app_hostnames" {
  type    = list(string)
  default = null
}

# ECS
variable "task_cpu" { type = number }
variable "task_memory" { type = number }
variable "cpu_architecture" { type = string }
variable "ecs_web_desired_count" { type = number }
variable "ecs_web_min_capacity" { type = number }
variable "ecs_web_max_capacity" { type = number }
variable "ecs_worker_desired_count" { type = number }
variable "ecs_worker_min_capacity" { type = number }
variable "ecs_worker_max_capacity" { type = number }
variable "ecs_autoscaling_cpu_target" { type = number }
variable "ecs_deployment_minimum_healthy_percent" { type = number }
variable "ecs_deployment_maximum_percent" { type = number }
variable "ecs_health_check_grace_period_seconds" { type = number }
variable "ecs_enable_execute_command" { type = bool }
variable "ecs_wait_for_steady_state" { type = bool }
variable "ecs_container_insights" { type = string }
variable "ecs_readonly_root_filesystem" { type = bool }
variable "ecs_tmpfs_size_mib" { type = number }
variable "ecs_capacity_provider_strategy" { type = any }
variable "ecs_scale_in_cooldown_seconds" { type = number }
variable "ecs_scale_out_cooldown_seconds" { type = number }
variable "worker_queue_command" { type = list(string) }

# WAF — disabled by default; owner uses Cloudflare WAF in front of the ALB
variable "waf_enabled" {
  type    = bool
  default = false
}
variable "waf_default_action" { type = string }
variable "waf_managed_rule_groups" { type = any }
variable "waf_rate_limit" { type = number }
variable "waf_rate_limit_count_only" { type = bool }
variable "waf_rate_limit_priority" { type = number }
variable "waf_blocked_ip_addresses" { type = list(string) }
variable "waf_allowed_ip_addresses" { type = list(string) }
variable "waf_redacted_log_fields" { type = list(string) }

# Pipeline — disabled until CodeConnections ARN is replaced
variable "pipeline_enabled" { type = bool }
variable "pipeline_source_connection_arn" { type = string }
variable "pipeline_source_repository_id" { type = string }
variable "pipeline_source_branch" { type = string }
variable "pipeline_buildspec_path" { type = string }
variable "pipeline_build_compute_type" { type = string }
variable "pipeline_build_image" { type = string }
variable "pipeline_build_timeout_minutes" { type = number }

# Scheduler
variable "scheduler_enabled" { type = bool }

# Observability — null until SNS topic is created manually
variable "alarm_sns_topic_arn" {
  type    = string
  default = null
}

# CloudFront alarm — null until the us-east-1 SNS topic is created manually
# (see docs/MANUAL-RESOURCES.md).
variable "cloudfront_alarm_sns_topic_arn" {
  type    = string
  default = null
}

# Laravel runtime
variable "app_name" { type = string }
variable "app_name_ar" {
  type    = string
  default = null
}
variable "upload_max_size" { type = string }
variable "queue_retry_after" { type = number }

# Media CDN
variable "media_cdn_price_class" { type = string }
variable "media_cdn_aliases" {
  type    = list(string)
  default = []
}
variable "media_cdn_certificate_arn" {
  type    = string
  default = null
}
variable "app_debug" { type = bool }
variable "mail_mailer" { type = string }
variable "ses_configuration_set" {
  description = "SES configuration set name (created manually). Null sends without one."
  type        = string
  default     = null
}

# Third-party integrations (non-secret env — secrets live in module.secrets)

variable "mail_from_address" { type = string }

variable "pipeline_manual_approval" {
  description = "Require a manual approval before the pipeline builds and deploys."
  type        = bool
  default     = false
}
