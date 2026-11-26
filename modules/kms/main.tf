# ---------------------------------------------------------------------------
# kms
#
# One customer-managed key per service, each with automatic rotation enabled
# (CIS AWS Foundations 3.6) and a per-service alias following the repository
# naming convention: alias/kms-{service}-{client}-{environment}.
#
# Key policies are built from the caller's own account identity - no account
# ID, partition or ARN is written literally anywhere in this module.
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

module "naming" {
  source         = "../naming"
  client_name    = var.client_name
  environment    = var.environment
  resource_types = [for service in keys(var.keys) : "kms-${service}"]
}

locals {
  account_root_arn = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root"

  # Management of the key: no cryptographic operations are granted here, so a
  # key administrator cannot read data encrypted with the key.
  administrator_actions = [
    "kms:CancelKeyDeletion",
    "kms:CreateAlias",
    "kms:DeleteAlias",
    "kms:DescribeKey",
    "kms:DisableKey",
    "kms:DisableKeyRotation",
    "kms:EnableKey",
    "kms:EnableKeyRotation",
    "kms:GetKeyPolicy",
    "kms:GetKeyRotationStatus",
    "kms:ListAliases",
    "kms:ListGrants",
    "kms:ListKeyPolicies",
    "kms:ListResourceTags",
    "kms:PutKeyPolicy",
    "kms:RevokeGrant",
    "kms:ScheduleKeyDeletion",
    "kms:TagResource",
    "kms:UntagResource",
    "kms:UpdateAlias",
    "kms:UpdateKeyDescription",
  ]

  # Cryptographic operations. Enumerated rather than "kms:Encrypt*" so the
  # policy carries no wildcard actions.
  user_actions = [
    "kms:Encrypt",
    "kms:Decrypt",
    "kms:ReEncryptFrom",
    "kms:ReEncryptTo",
    "kms:GenerateDataKey",
    "kms:GenerateDataKeyWithoutPlaintext",
    "kms:DescribeKey",
  ]
}

data "aws_iam_policy_document" "key" {
  for_each = var.keys

  # Without this statement the key becomes unmanageable: IAM policies in the
  # account have no effect on a KMS key unless the key policy delegates to the
  # account root. This is the AWS-documented default and the only statement in
  # the repository that carries a wildcard action.
  statement {
    sid    = "EnableIAMPoliciesInThisAccount"
    effect = "Allow"

    principals {
      type        = "AWS"
      identifiers = [local.account_root_arn]
    }

    actions   = ["kms:*"]
    resources = ["*"]
  }

  dynamic "statement" {
    for_each = length(each.value.administrator_role_arns) > 0 ? [1] : []

    content {
      sid    = "AllowKeyAdministration"
      effect = "Allow"

      principals {
        type        = "AWS"
        identifiers = each.value.administrator_role_arns
      }

      actions   = local.administrator_actions
      resources = ["*"]
    }
  }

  dynamic "statement" {
    for_each = length(each.value.user_role_arns) > 0 ? [1] : []

    content {
      sid    = "AllowCryptographicOperations"
      effect = "Allow"

      principals {
        type        = "AWS"
        identifiers = each.value.user_role_arns
      }

      actions   = local.user_actions
      resources = ["*"]
    }
  }

  # Services such as RDS, ElastiCache and AWS Backup create grants on behalf of
  # a principal. The condition confines the permission to that pattern.
  dynamic "statement" {
    for_each = length(each.value.user_role_arns) > 0 ? [1] : []

    content {
      sid    = "AllowGrantsForAWSResources"
      effect = "Allow"

      principals {
        type        = "AWS"
        identifiers = each.value.user_role_arns
      }

      actions   = ["kms:CreateGrant", "kms:ListGrants", "kms:RevokeGrant"]
      resources = ["*"]

      condition {
        test     = "Bool"
        variable = "kms:GrantIsForAWSResource"
        values   = ["true"]
      }
    }
  }

  dynamic "statement" {
    for_each = { for principal in each.value.service_principals : principal.service => principal }

    content {
      sid    = "AllowService${replace(replace(statement.value.service, ".", ""), "-", "")}"
      effect = "Allow"

      principals {
        type        = "Service"
        identifiers = [statement.value.service]
      }

      actions   = concat(local.user_actions, ["kms:CreateGrant"])
      resources = ["*"]

      # Confines the service principal to resources in this account, closing
      # the confused-deputy path where another account's resource in the same
      # service asks AWS to use this key.
      dynamic "condition" {
        for_each = statement.value.condition != null ? [statement.value.condition] : []

        content {
          test     = condition.value.test
          variable = condition.value.variable
          values   = condition.value.values
        }
      }

      dynamic "condition" {
        for_each = statement.value.condition == null ? [1] : []

        content {
          test     = "StringEquals"
          variable = "aws:SourceAccount"
          values   = [data.aws_caller_identity.current.account_id]
        }
      }
    }
  }
}

resource "aws_kms_key" "this" {
  for_each = var.keys

  description             = each.value.description
  deletion_window_in_days = each.value.deletion_window_in_days
  multi_region            = each.value.multi_region
  policy                  = data.aws_iam_policy_document.key[each.key].json

  # Rotation is a security control, not an environment choice: it is on for
  # every customer-managed key in every account. Only the interval is tunable.
  enable_key_rotation     = true
  rotation_period_in_days = each.value.rotation_period_in_days

  tags = {
    Name = module.naming.names["kms-${each.key}"]
  }
}

resource "aws_kms_alias" "this" {
  for_each = var.keys

  name          = "alias/${module.naming.names["kms-${each.key}"]}"
  target_key_id = aws_kms_key.this[each.key].key_id
}

# A key's resource policy is usually consistent within seconds, but AWS
# documents occasional propagation delay of longer for a key that was just
# created. Services that check the policy synchronously - CloudWatch Logs
# creating a log group, S3 applying default encryption - can lose that race
# when the consuming resource lands in the same apply as the key itself. This
# is a well-known, well-documented gotcha, not specific to this repository.
#
# time_sleep only sleeps when it is itself being created, so this costs one
# short wait on the apply that first creates each key and nothing on every
# apply after. The outputs below depend on it, so anything that consumes a key
# ARN waits for propagation without needing to know why.
resource "time_sleep" "propagation" {
  for_each = var.keys

  create_duration = "20s"

  depends_on = [aws_kms_key.this, aws_kms_alias.this]
}
