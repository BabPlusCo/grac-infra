variable "client_name" { type = string }
variable "environment" { type = string }
variable "kms_key_arn" { type = string }
variable "log_retention_in_days" { type = number }
variable "container_insights" { type = string }

variable "capacity_provider_strategy" {
  type = list(object({
    capacity_provider = string
    weight            = number
    base              = optional(number, 0)
  }))
}
