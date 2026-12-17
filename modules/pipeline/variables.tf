variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

# ---------------------------------------------------------------------------
# Source
# ---------------------------------------------------------------------------

variable "source_connection_arn" {
  description = "ARN of the CodeStar/CodeConnections connection to GitHub (authorised in the console)."
  type        = string
}

variable "source_repository_id" {
  description = "Repository in \"owner/name\" form, e.g. \"BabPlusCo/grac\"."
  type        = string
}

variable "source_branch" {
  description = "Branch whose pushes trigger this pipeline (e.g. development, master)."
  type        = string
}

variable "buildspec_path" {
  description = "Path to the buildspec within the source repository."
  type        = string
  default     = "buildspec.yml"
}

# ---------------------------------------------------------------------------
# Deployment targets — buildspec reads extra_environment_variables
# ---------------------------------------------------------------------------

variable "ecs_cluster_name" {
  description = "ECS cluster name passed to the buildspec."
  type        = string
}

variable "ecs_cluster_arn" {
  description = "ECS cluster ARN, used to scope ecs:RunTask for database migrations."
  type        = string
}

variable "ecr_repository_arns" {
  description = "ECR repository ARNs the build role may push to."
  type        = list(string)

  validation {
    condition     = length(var.ecr_repository_arns) >= 1
    error_message = "At least one ECR repository ARN is required."
  }
}

variable "ecs_service_arns" {
  description = "ECS service ARNs the build role may update."
  type        = list(string)

  validation {
    condition     = length(var.ecs_service_arns) >= 1
    error_message = "At least one ECS service ARN is required."
  }
}

variable "pass_role_arns" {
  description = "Task and execution role ARNs for iam:PassRole when registering task definitions and running migration tasks."
  type        = list(string)
}

variable "extra_environment_variables" {
  description = "Additional plain environment variables for the buildspec (ECR repo names, service names, subnets, etc.)."
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# Build environment
# ---------------------------------------------------------------------------

variable "build_compute_type" {
  description = "CodeBuild compute size."
  type        = string
  default     = "BUILD_GENERAL1_MEDIUM"
}

variable "build_image" {
  description = "CodeBuild managed image."
  type        = string
  default     = "aws/codebuild/amazonlinux2-x86_64-standard:5.0"
}

variable "build_timeout_minutes" {
  description = "Minutes before CodeBuild abandons a build."
  type        = number
  default     = 45

  validation {
    condition     = var.build_timeout_minutes >= 5 && var.build_timeout_minutes <= 480
    error_message = "build_timeout_minutes must be between 5 and 480."
  }
}

# ---------------------------------------------------------------------------
# Encryption and logging
# ---------------------------------------------------------------------------

variable "kms_key_arn" {
  description = "Customer-managed KMS key ARN encrypting build artifacts and the build log group."
  type        = string
}

variable "log_retention_in_days" {
  description = "Retention for the CodeBuild log group."
  type        = number
}

variable "artifact_bucket_force_destroy" {
  description = "Allow destroy to remove the artifact bucket with objects still in it."
  type        = bool
}

variable "manual_approval_enabled" {
  description = "Insert a manual approval stage between Source and BuildAndDeploy."
  type        = bool
  default     = false
}

variable "approval_sns_topic_arn" {
  description = "Optional SNS topic notified when an approval is waiting."
  type        = string
  default     = null
}
