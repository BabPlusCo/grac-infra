variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

variable "bucket_name_suffix_strategy" {
  description = "How global uniqueness is achieved: \"account_id\" appends the account the bucket is created in (deterministic, reproducible); \"random\" appends a generated hex string held in state (use when the account ID must not be exposed in a public-facing name)."
  type        = string

  validation {
    condition     = contains(["account_id", "random"], var.bucket_name_suffix_strategy)
    error_message = "bucket_name_suffix_strategy must be \"account_id\" or \"random\"."
  }
}

variable "buckets" {
  description = <<-EOT
    Buckets to create, keyed by purpose. Key "uploads" produces
    s3-uploads-{client}-{environment}-{suffix}.

    Every bucket gets Block Public Access (all four settings), default
    encryption, bucket-owner-enforced ownership and a TLS-only bucket policy;
    those are not configurable. Per bucket:

      kms_key_arn              - CMK for SSE-KMS. Null selects SSE-S3
                                 (AES256), which is required for log buckets
                                 written by services that cannot assume a CMK
                                 grant.
      versioning_enabled       - object versioning.
      force_destroy            - allow `tofu destroy` to delete a non-empty
                                 bucket. Keep false for anything holding data.
      deny_unencrypted_uploads - additionally reject PutObject calls that do
                                 not request encryption explicitly.
      lifecycle_rules          - transitions and expirations.
      logging                  - server access logging to another bucket in
                                 this same module call, by map key.
      cloudfront_oac_read      - allow CloudFront (Origin Access Control) to
                                 GetObject, optionally scoped to specific
                                 distribution ARNs and object key patterns.
      alb_log_delivery         - allow the Elastic Load Balancing log delivery
                                 principal to write access logs.
      aws_log_delivery         - allow delivery.logs.amazonaws.com to write
                                 (CloudFront standard logging v2, VPC flow
                                 logs delivered to S3).
      reader_role_arns /
      writer_role_arns         - IAM principals granted read or read-write.
      cors_rules               - browser CORS configuration.
  EOT

  type = map(object({
    kms_key_arn              = optional(string)
    versioning_enabled       = bool
    force_destroy            = optional(bool, false)
    deny_unencrypted_uploads = optional(bool, false)

    lifecycle_rules = optional(list(object({
      id                                     = string
      enabled                                = bool
      prefix                                 = optional(string, "")
      abort_incomplete_multipart_upload_days = optional(number)
      expiration_days                        = optional(number)
      noncurrent_version_expiration_days     = optional(number)
      newer_noncurrent_versions              = optional(number)
      transitions = optional(list(object({
        days          = number
        storage_class = string
      })), [])
      noncurrent_version_transitions = optional(list(object({
        days          = number
        storage_class = string
      })), [])
    })), [])

    logging = optional(object({
      target_bucket_key = string
      target_prefix     = string
    }))

    cloudfront_oac_read = optional(object({
      distribution_arns = optional(list(string), [])
      # Object key patterns CloudFront may read. Anything else in the bucket
      # stays unreachable through the distribution.
      path_patterns = optional(list(string), ["*"])
    }))

    alb_log_delivery = optional(bool, false)
    aws_log_delivery = optional(bool, false)

    reader_role_arns = optional(list(string), [])
    writer_role_arns = optional(list(string), [])

    cors_rules = optional(list(object({
      allowed_headers = optional(list(string), [])
      allowed_methods = list(string)
      allowed_origins = list(string)
      expose_headers  = optional(list(string), [])
      max_age_seconds = optional(number)
    })), [])
  }))

  validation {
    condition     = alltrue([for name, _ in var.buckets : can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", name))])
    error_message = "Bucket map keys must be lowercase alphanumeric with internal hyphens; they become part of the bucket name."
  }

  validation {
    condition = alltrue([
      for bucket in var.buckets : alltrue([
        for rule in bucket.lifecycle_rules : alltrue([
          for transition in rule.transitions :
          contains(["STANDARD_IA", "ONEZONE_IA", "INTELLIGENT_TIERING", "GLACIER_IR", "GLACIER", "DEEP_ARCHIVE"], transition.storage_class)
        ])
      ])
    ])
    error_message = "Lifecycle transition storage_class must be one of STANDARD_IA, ONEZONE_IA, INTELLIGENT_TIERING, GLACIER_IR, GLACIER, DEEP_ARCHIVE."
  }

  validation {
    condition = alltrue([
      for bucket in var.buckets :
      bucket.logging == null ? true : contains(keys(var.buckets), bucket.logging.target_bucket_key)
    ])
    error_message = "logging.target_bucket_key must reference another bucket key in this same module call."
  }
}
