variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

variable "vpc_id" {
  description = "ID of the VPC the replication group and its security group live in."
  type        = string
}

variable "subnet_ids" {
  description = "Subnet IDs for the cache subnet group. Use the isolated data tier."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 1
    error_message = "At least one subnet is required; multi-AZ replication needs at least two."
  }
}

variable "ingress_security_group_ids" {
  description = "Security group IDs allowed to reach the cache port."
  type        = list(string)

  validation {
    condition     = length(var.ingress_security_group_ids) > 0
    error_message = "At least one source security group is required, otherwise nothing can reach the cache."
  }
}

variable "engine_version" {
  description = "Redis engine version, e.g. \"7.1\"."
  type        = string
}

variable "parameter_group_family" {
  description = "Parameter group family matching the engine version, e.g. \"redis7\"."
  type        = string
}

variable "node_type" {
  description = "Cache node type, e.g. \"cache.t3.micro\"."
  type        = string
}

variable "num_cache_clusters" {
  description = "Number of nodes in the replication group: one primary plus (n-1) read replicas. 1 means no replica and no failover."
  type        = number

  validation {
    condition     = var.num_cache_clusters >= 1 && var.num_cache_clusters <= 6
    error_message = "num_cache_clusters must be between 1 and 6."
  }
}

variable "automatic_failover_enabled" {
  description = "Promote a replica automatically when the primary fails. Requires num_cache_clusters >= 2."
  type        = bool
}

variable "multi_az_enabled" {
  description = "Place replicas in different availability zones. Requires automatic_failover_enabled."
  type        = bool
}

variable "port" {
  description = "Port the cache listens on."
  type        = number
  default     = 6379
}

variable "auth_token" {
  description = "Redis AUTH token, supplied from the secrets module. Requires encryption in transit, which this module enables unconditionally."
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.auth_token) >= 16 && length(var.auth_token) <= 128
    error_message = "auth_token must be between 16 and 128 characters."
  }
}

variable "kms_key_arn" {
  description = "Customer-managed KMS key ARN for encryption at rest. ElastiCache obtains a grant on this key using the caller's own IAM permissions, so no explicit resource-policy statement is required for this use."
  type        = string
}

variable "log_kms_key_arn" {
  description = "Customer-managed KMS key ARN for the slow-log and engine-log CloudWatch groups. Deliberately separate from kms_key_arn: CloudWatch Logs does not use grants, it requires an explicit resource-policy statement on the key permitting the logs.<region> service principal - pass the key that carries that statement (typically a shared \"logs\" key), not this cache's own dedicated key."
  type        = string
}

variable "snapshot_retention_limit" {
  description = "Days of automatic snapshots to retain. 0 disables snapshots entirely."
  type        = number
}

variable "snapshot_window" {
  description = "Daily snapshot window in UTC, e.g. \"03:00-04:00\". Must not overlap maintenance_window."
  type        = string
}

variable "maintenance_window" {
  description = "Weekly maintenance window in UTC, e.g. \"sun:05:00-sun:06:00\"."
  type        = string
}

variable "apply_immediately" {
  description = "Apply modifications at once rather than in the maintenance window."
  type        = bool
}

variable "auto_minor_version_upgrade" {
  description = "Apply minor engine upgrades during the maintenance window."
  type        = bool
}

variable "log_retention_in_days" {
  description = "Retention for the slow-log and engine-log CloudWatch groups."
  type        = number
}

variable "parameters" {
  description = "Engine parameters, e.g. [{ name = \"maxmemory-policy\", value = \"allkeys-lru\" }]."
  type = list(object({
    name  = string
    value = string
  }))
}
