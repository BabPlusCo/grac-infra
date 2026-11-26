variable "client_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  type = list(string)
}

variable "ingress_security_group_ids" {
  type = list(string)
}

variable "engine_version" {
  type = string
}

variable "parameter_group_family" {
  type = string
}

variable "database_name" {
  type = string
}

variable "master_username" {
  type = string
}

variable "master_password" {
  type      = string
  sensitive = true
}

variable "instance_class" {
  type = string
}

variable "allocated_storage" {
  type    = number
  default = 20
}

variable "max_allocated_storage" {
  type    = number
  default = 100
}

variable "port" {
  type    = number
  default = 3306
}

variable "kms_key_arn" {
  type = string
}

variable "backup_retention_period" {
  type = number
}

variable "backup_window" {
  type = string
}

variable "maintenance_window" {
  type = string
}

variable "deletion_protection" {
  type = bool
}

variable "skip_final_snapshot" {
  type = bool
}

variable "apply_immediately" {
  type = bool
}

variable "multi_az" {
  type    = bool
  default = false
}

variable "parameters" {
  type = list(object({
    name         = string
    value        = string
    apply_method = optional(string, "immediate")
  }))
  default = []
}

variable "enabled_cloudwatch_logs_exports" {
  description = "MariaDB log types published to CloudWatch (e.g. error, slowquery). Enable slow_query_log in parameters when using slowquery."
  type        = list(string)
  default     = []
}

variable "cloudwatch_log_retention_in_days" {
  description = "Retention for /aws/rds/instance/... log groups. Null skips managing log groups (RDS default: never expire)."
  type        = number
  default     = null
}
