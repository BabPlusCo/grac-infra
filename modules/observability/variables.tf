variable "client_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "aws_region" {
  description = "Region dimension for regional WAF metrics."
  type        = string
}

variable "sns_topic_arn" {
  description = "Existing SNS topic ARN. Alarms publish ALARM, OK, and INSUFFICIENT_DATA here (pipeline skips INSUFFICIENT_DATA to avoid noise when idle)."
  type        = string
}

variable "alb_arn_suffix" {
  type = string
}

variable "target_group_arn_suffix" {
  type = string
}

variable "ecs_cluster_name" {
  type = string
}

variable "ecs_web_service_name" {
  type = string
}

variable "ecs_worker_service_name" {
  description = "ECS queue worker service name (GraspCore worker, not a separate API service)."
  type        = string
}

variable "ecs_web_min_capacity" {
  type = number
}

variable "ecs_worker_min_capacity" {
  type = number
}

variable "rds_instance_identifier" {
  description = "RDS MariaDB instance identifier for CloudWatch RDS metrics."
  type        = string
}

variable "redis_replication_group_id" {
  type = string
}

variable "waf_web_acl_name" {
  description = "Regional WAF Web ACL name for dashboard metrics. Null when WAF is disabled (e.g. Cloudflare in front)."
  type        = string
  default     = null
}

variable "pipeline_name" {
  description = "CodePipeline name for failure alarms. Null when pipeline is disabled."
  type        = string
  default     = null
}

variable "target_5xx_threshold" {
  description = "Sum of target 5xx over 5 minutes that triggers the alarm."
  type        = number
  default     = 10
}

variable "elb_5xx_threshold" {
  description = "Sum of ALB 5xx over 5 minutes that triggers the alarm."
  type        = number
  default     = 5
}

variable "rds_cpu_threshold" {
  description = "RDS CPU utilization percentage that triggers the alarm."
  type        = number
  default     = 85
}

variable "ses_alarms_enabled" {
  description = "Create SES reputation alarms (bounce, complaint, reject). SES itself is set up manually."
  type        = bool
  default     = false
}

variable "ses_bounce_rate_threshold" {
  description = "Reputation.BounceRate (fraction, 0.04 = 4%) that triggers the alarm. SES warns at 5%."
  type        = number
  default     = 0.04
}

variable "ses_complaint_rate_threshold" {
  description = "Reputation.ComplaintRate (fraction, 0.0008 = 0.08%) that triggers the alarm. SES warns at 0.1%."
  type        = number
  default     = 0.0008
}

variable "scheduler_rule_name" {
  description = "EventBridge rule that runs the Laravel scheduler. Null when the scheduler is disabled."
  type        = string
  default     = null
}

variable "rds_free_storage_bytes_threshold" {
  description = "Alarm when RDS free storage falls below this many bytes."
  type        = number
  default     = 10737418240 # 10 GiB
}

variable "rds_freeable_memory_bytes_threshold" {
  description = "Alarm when RDS freeable memory falls below this many bytes."
  type        = number
  default     = 268435456 # 256 MiB
}

variable "rds_connections_threshold" {
  description = "Alarm when RDS connections exceed this count."
  type        = number
  default     = 300
}

variable "redis_memory_percent_threshold" {
  description = "Alarm when Redis memory usage exceeds this percentage."
  type        = number
  default     = 80
}

variable "redis_evictions_threshold" {
  description = "Alarm when Redis evicts more than this many keys in 5 minutes."
  type        = number
  default     = 0
}

variable "waf_blocked_requests_threshold" {
  description = "Alarm when the WAF blocks more than this many requests in 5 minutes."
  type        = number
  default     = 1000
}
