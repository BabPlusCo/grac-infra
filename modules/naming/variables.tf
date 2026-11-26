variable "client_name" {
  description = "Client identifier used in every resource name (lowercase, e.g. \"graspcore\")."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.client_name))
    error_message = "client_name must be lowercase alphanumeric with internal hyphens; S3, RDS and several other services reject uppercase."
  }
}

variable "environment" {
  description = "Environment identifier used in every resource name (lowercase, e.g. \"dev\", \"prod\")."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.environment))
    error_message = "environment must be lowercase alphanumeric with internal hyphens."
  }
}

variable "resource_types" {
  description = "Resource type prefixes to generate names for, e.g. [\"vpc\", \"igw\", \"rds\"]. Each becomes {type}-{client_name}-{environment}."
  type        = list(string)

  validation {
    condition     = length(var.resource_types) > 0
    error_message = "resource_types must contain at least one entry."
  }

  validation {
    condition     = alltrue([for t in var.resource_types : can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", t))])
    error_message = "Every resource type must be lowercase alphanumeric with internal hyphens."
  }
}
