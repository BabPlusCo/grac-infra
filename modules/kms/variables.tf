variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

variable "keys" {
  description = <<-EOT
    Customer-managed keys to create, keyed by service. The map key becomes the
    alias: key "rds" produces alias/kms-rds-{client}-{environment}.

    Per key:
      description             - free text shown in the KMS console.
      deletion_window_in_days - 7-30; the window during which a scheduled
                                deletion can still be cancelled.
      rotation_period_in_days - 90-2560; automatic rotation interval.
      multi_region            - replicate the key material across regions.
      administrator_role_arns - principals allowed to manage the key but not
                                to use it for cryptographic operations.
      user_role_arns          - principals allowed to encrypt and decrypt.
      service_principals      - AWS service principals allowed to use the key,
                                each optionally scoped by a policy condition.
  EOT

  type = map(object({
    description             = string
    deletion_window_in_days = number
    rotation_period_in_days = optional(number, 365)
    multi_region            = optional(bool, false)
    administrator_role_arns = optional(list(string), [])
    user_role_arns          = optional(list(string), [])
    service_principals = optional(list(object({
      service = string
      condition = optional(object({
        test     = string
        variable = string
        values   = list(string)
      }))
    })), [])
  }))

  validation {
    condition     = alltrue([for k in var.keys : k.deletion_window_in_days >= 7 && k.deletion_window_in_days <= 30])
    error_message = "deletion_window_in_days must be between 7 and 30."
  }

  validation {
    condition     = alltrue([for k in var.keys : k.rotation_period_in_days >= 90 && k.rotation_period_in_days <= 2560])
    error_message = "rotation_period_in_days must be between 90 and 2560."
  }

  validation {
    condition     = alltrue([for name, _ in var.keys : can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", name))])
    error_message = "Key map keys must be lowercase alphanumeric with internal hyphens; they become KMS alias names."
  }
}
