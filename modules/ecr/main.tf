# ---------------------------------------------------------------------------
# ecr
#
# Container repositories with scan-on-push, KMS encryption at rest, immutable
# tags and a lifecycle policy that stops the registry growing without bound.
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

module "naming" {
  source         = "../naming"
  client_name    = var.client_name
  environment    = var.environment
  resource_types = [for application in keys(var.repositories) : "ecr-${application}"]
}

resource "aws_ecr_repository" "this" {
  for_each = var.repositories

  name                 = module.naming.names["ecr-${each.key}"]
  image_tag_mutability = each.value.image_tag_mutability
  force_delete         = each.value.force_delete

  # AWS FSBP ECR.1: basic scanning on every push, so a known-vulnerable base
  # image is flagged before it is ever referenced by a task definition.
  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "KMS"
    kms_key         = var.kms_key_arn
  }
}

# Two rules, evaluated in priority order: expire untagged images quickly (they
# are layers orphaned by a retag and are never pulled), then cap the number of
# tagged images kept per prefix.
resource "aws_ecr_lifecycle_policy" "this" {
  for_each = var.repositories

  repository = aws_ecr_repository.this[each.key].name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images after ${each.value.untagged_expiry_days} days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = each.value.untagged_expiry_days
        }
        action = {
          type = "expire"
        }
      },
      {
        rulePriority = 2
        description  = "Keep the ${each.value.tagged_image_count} most recent tagged images"
        selection = {
          tagStatus     = "tagged"
          tagPrefixList = each.value.tagged_image_prefixes
          countType     = "imageCountMoreThan"
          countNumber   = each.value.tagged_image_count
        }
        action = {
          type = "expire"
        }
      },
    ]
  })
}

data "aws_iam_policy_document" "repository" {
  for_each = { for application, repository in var.repositories : application => repository if length(repository.pull_account_ids) > 0 }

  statement {
    sid    = "AllowCrossAccountPull"
    effect = "Allow"

    principals {
      type = "AWS"
      identifiers = [
        for account_id in each.value.pull_account_ids :
        "arn:${data.aws_partition.current.partition}:iam::${account_id}:root"
      ]
    }

    # Read-only: pulling an image, never pushing one. Promotion between
    # environments is a push by CI into the target registry, not a write from
    # one account into another's.
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:DescribeImages",
      "ecr:DescribeRepositories",
      "ecr:GetDownloadUrlForLayer",
      "ecr:ListImages",
    ]
  }
}

resource "aws_ecr_repository_policy" "this" {
  for_each = data.aws_iam_policy_document.repository

  repository = aws_ecr_repository.this[each.key].name
  policy     = each.value.json
}
