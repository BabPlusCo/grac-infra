variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

variable "kms_key_arn" {
  description = "Customer-managed KMS key ARN encrypting image layers at rest."
  type        = string
}

variable "repositories" {
  description = <<-EOT
    Repositories to create, keyed by application. Key "api" produces
    ecr-api-{client}-{environment}.

      image_tag_mutability    - IMMUTABLE prevents a tag being repointed at a
                                different image, so a task definition pinned to
                                a tag always runs the image that was reviewed.
      force_delete            - allow `tofu destroy` to delete a repository
                                that still holds images.
      untagged_expiry_days    - delete untagged images this many days after
                                push. Untagged images are almost always layers
                                orphaned by a retag.
      tagged_image_count      - number of tagged images to keep per prefix.
      tagged_image_prefixes   - tag prefixes the retention count applies to,
                                e.g. ["v", "release"].
      pull_account_ids        - accounts allowed to pull, for the case where
                                one environment's images are promoted into
                                another account.
  EOT

  type = map(object({
    image_tag_mutability  = string
    force_delete          = optional(bool, false)
    untagged_expiry_days  = number
    tagged_image_count    = number
    tagged_image_prefixes = list(string)
    pull_account_ids      = optional(list(string), [])
  }))

  validation {
    condition = alltrue([
      for repository in var.repositories :
      contains(["MUTABLE", "IMMUTABLE"], repository.image_tag_mutability)
    ])
    error_message = "image_tag_mutability must be MUTABLE or IMMUTABLE."
  }

  validation {
    condition     = alltrue([for name, _ in var.repositories : can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", name))])
    error_message = "Repository map keys must be lowercase alphanumeric with internal hyphens."
  }

  validation {
    condition = alltrue([
      for repository in var.repositories :
      repository.tagged_image_count >= 1 && length(repository.tagged_image_prefixes) > 0
    ])
    error_message = "tagged_image_count must be at least 1 and tagged_image_prefixes must not be empty, otherwise the lifecycle policy would expire every tagged image."
  }
}
