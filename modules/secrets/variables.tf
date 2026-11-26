variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

variable "kms_key_arn" {
  description = "Customer-managed KMS key ARN encrypting every secret in this module call."
  type        = string
}

variable "secrets" {
  description = <<-EOT
    Secrets to create, keyed by purpose. Key "redis-auth" produces
    secret-redis-auth-{client}-{environment}.

    Exactly one of generate_password or secret_string must be set per entry:

      generate_password        - generate a random value at create time. The
                                 value is written to state, so state must be
                                 encrypted and access-controlled (it is: the
                                 backend bucket is SSE-KMS with BPA).
      secret_string            - supply the value explicitly, e.g. from a
                                 TF_VAR_ environment variable. Never commit a
                                 literal here.
      password_length          - length of the generated value.
      special                  - include non-alphanumeric characters. Set false
                                 for ElastiCache AUTH tokens (alphanumeric only
                                 is the most compatible with the AWS API).
      special_characters       - when special is true, the exact set of
                                 non-alphanumeric characters allowed. The
                                 default omits quotes, backslash, @ and /.
      recovery_window_in_days  - 0 deletes immediately, 7-30 keeps the secret
                                 recoverable after `tofu destroy`.
      rotation                 - Lambda-backed automatic rotation.
  EOT

  type = map(object({
    description             = string
    generate_password       = optional(bool, false)
    secret_string           = optional(string)
    password_length         = optional(number, 32)
    special                 = optional(bool, true)
    special_characters      = optional(string, "!#%*()-_=+[]{}:?")
    recovery_window_in_days = number
    rotation = optional(object({
      lambda_arn               = string
      automatically_after_days = number
    }))
  }))

  # Deliberately not marked sensitive as a whole: for_each cannot consume a
  # sensitive value, and the map's keys and descriptions are not secret. The
  # one field that is - secret_string - is wrapped in sensitive() at the point
  # of use, so it stays redacted in plan output.

  validation {
    condition = alltrue([
      for secret in var.secrets :
      (secret.generate_password == true) != (secret.secret_string != null)
    ])
    error_message = "Each secret must set exactly one of generate_password = true or secret_string."
  }

  validation {
    condition = alltrue([
      for secret in var.secrets :
      secret.recovery_window_in_days == 0 || (secret.recovery_window_in_days >= 7 && secret.recovery_window_in_days <= 30)
    ])
    error_message = "recovery_window_in_days must be 0 (immediate deletion) or between 7 and 30."
  }

  validation {
    condition = alltrue([
      for secret in var.secrets :
      secret.password_length >= 16 && secret.password_length <= 128
    ])
    error_message = "password_length must be between 16 and 128; ElastiCache AUTH tokens cap at 128."
  }
}
