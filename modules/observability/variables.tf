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
