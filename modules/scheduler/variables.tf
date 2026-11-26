variable "client_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "enabled" {
  type    = bool
  default = true
}

variable "ecs_cluster_arn" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  type = list(string)
}

variable "container_name" {
  type = string
}

variable "container_image" {
  description = "Bootstrap image when the task definition family does not exist yet."
  type        = string
}

variable "aws_profile" {
  description = "AWS CLI profile for resolve_container_image.sh (must match the OpenTofu provider profile on local applies)."
  type        = string
  default     = null
}

variable "container_command" {
  type    = list(string)
  default = ["php", "artisan", "schedule:run"]
}

variable "environment_variables" {
  type = map(string)
}

variable "secrets" {
  type = map(string)
}

variable "task_cpu" {
  type = number
}

variable "task_memory" {
  type = number
}

variable "cpu_architecture" {
  type = string
}

variable "readonly_root_filesystem" {
  type = bool
}

variable "tmpfs_size_mib" {
  type = number
}

variable "kms_key_arn" {
  type = string
}

variable "secrets_kms_key_arns" {
  type = list(string)
}

variable "log_retention_in_days" {
  type = number
}

variable "ecr_repository_arns" {
  type = list(string)
}

variable "task_policy_statements" {
  type = list(object({
    sid       = string
    effect    = string
    actions   = list(string)
    resources = list(string)
  }))
  default = []
}

variable "https_egress_cidr_blocks" {
  type = list(string)
}

variable "additional_egress_cidr_rules" {
  type = list(object({
    description = string
    cidr_ipv4   = string
    port        = number
  }))
  default = []
}

variable "schedule_expression" {
  type    = string
  default = "rate(1 minute)"
}
