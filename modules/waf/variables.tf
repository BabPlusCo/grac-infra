variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

variable "scope" {
  description = "CLOUDFRONT for the edge web ACL - which only exists in us-east-1, so the caller must pass the us_east_1 provider - or REGIONAL for one attached to an ALB."
  type        = string

  validation {
    condition     = contains(["CLOUDFRONT", "REGIONAL"], var.scope)
    error_message = "scope must be CLOUDFRONT or REGIONAL."
  }
}

variable "default_action" {
  description = "What happens to a request no rule matched: \"allow\" or \"block\"."
  type        = string

  validation {
    condition     = contains(["allow", "block"], var.default_action)
    error_message = "default_action must be allow or block."
  }
}

variable "managed_rule_groups" {
  description = <<-EOT
    AWS-managed rule groups, evaluated in ascending priority.

      count_override - evaluate the group but only count matches instead of
                       blocking. Deploy every new rule group this way first.
      excluded_rules - individual rules within the group to force to count.
  EOT

  type = list(object({
    name           = string
    vendor_name    = string
    priority       = number
    count_override = bool
    excluded_rules = optional(list(string), [])
  }))

  validation {
    condition     = length(distinct([for group in var.managed_rule_groups : group.priority])) == length(var.managed_rule_groups)
    error_message = "Every managed rule group needs a distinct priority."
  }
}

variable "rate_limit" {
  description = "Requests per five-minute window from a single IP before the rate rule fires."
  type        = number

  validation {
    condition     = var.rate_limit >= 10
    error_message = "rate_limit must be at least 10, the WAF minimum."
  }
}

variable "rate_limit_count_only" {
  description = "Count rate-limit matches instead of blocking."
  type        = bool
}

variable "rate_limit_priority" {
  description = "Evaluation priority of the rate-based rule relative to the managed rule groups."
  type        = number
}

variable "blocked_ip_addresses" {
  description = "CIDR blocks refused outright. Empty list creates no IP set."
  type        = list(string)
}

variable "allowed_ip_addresses" {
  description = "CIDR blocks allowed through unconditionally. Empty list creates no IP set."
  type        = list(string)
}

variable "log_retention_in_days" {
  description = "Retention for the WAF log group."
  type        = number
}

variable "log_kms_key_arn" {
  description = "KMS key ARN encrypting the WAF log group. Must be in the same region as the web ACL."
  type        = string
}

variable "redacted_log_fields" {
  description = "Header names redacted from WAF logs, e.g. [\"authorization\", \"cookie\"]."
  type        = list(string)
}
