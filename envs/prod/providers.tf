# ---------------------------------------------------------------------------
# Providers
#
# Local applies use the AWS CLI profile for this environment:
#
#     export AWS_PROFILE=graspcore-dev   # or graspcore-prod in envs/prod
#     tofu init
#     tofu plan
#
# aws_profile in terraform.tfvars pins the profile in code so a stale shell
# export cannot apply dev into prod. main.tf asserts the account matches
# var.account_id.
#
# CI should set deployment_role_name instead of relying on a named profile.
# ---------------------------------------------------------------------------

terraform {
  required_version = ">= 1.8.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0.0, < 7.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.6.0, < 4.0.0"
    }
  }
}

provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile

  dynamic "assume_role" {
    for_each = var.deployment_role_name != null ? [1] : []

    content {
      role_arn     = "arn:aws:iam::${var.account_id}:role/${var.deployment_role_name}"
      session_name = "tofu-${var.client_name}-${var.environment}"
    }
  }

  default_tags {
    tags = {
      Client      = var.client_tag
      Environment = var.environment
      Project     = var.project
      ManagedBy   = "OpenTofu"
      aws-apn-id  = var.aws_apn_id
    }
  }
}

# CloudFront metrics (and so CloudFront alarms and their SNS topic) exist only
# in us-east-1. Used by module.cloudfront_alarms.
provider "aws" {
  alias   = "us_east_1"
  region  = "us-east-1"
  profile = var.aws_profile

  dynamic "assume_role" {
    for_each = var.deployment_role_name != null ? [1] : []

    content {
      role_arn     = "arn:aws:iam::${var.account_id}:role/${var.deployment_role_name}"
      session_name = "tofu-${var.client_name}-${var.environment}"
    }
  }

  default_tags {
    tags = {
      Client      = var.client_tag
      Environment = var.environment
      Project     = var.project
      ManagedBy   = "OpenTofu"
      aws-apn-id  = var.aws_apn_id
    }
  }
}
