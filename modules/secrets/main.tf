# ---------------------------------------------------------------------------
# secrets
#
# Secrets Manager entries encrypted with a customer-managed KMS key, with
# optional Lambda-backed rotation.
#
# The RDS master password is deliberately NOT managed here - the rds module
# uses manage_master_user_password, which has RDS generate and rotate the
# credential itself so that it never passes through OpenTofu state. This module
# holds the secrets that have no such native option: the ElastiCache AUTH
# token, application signing keys, third-party API credentials.
# ---------------------------------------------------------------------------

module "naming" {
  source         = "../naming"
  client_name    = var.client_name
  environment    = var.environment
  resource_types = [for purpose in keys(var.secrets) : "secret-${purpose}"]
}

locals {
  generated = { for purpose, secret in var.secrets : purpose => secret if secret.generate_password }
}

resource "random_password" "this" {
  for_each = local.generated

  length  = each.value.password_length
  special = each.value.special

  # ElastiCache AUTH tokens and most connection-string formats break on quotes,
  # backslashes, @ and /; the AWS API also rejects some symbols (e.g. %). Use
  # special = false for redis-auth unless you have verified the charset.
  override_special = each.value.special ? each.value.special_characters : null
}

resource "aws_secretsmanager_secret" "this" {
  for_each = var.secrets

  name                    = module.naming.names["secret-${each.key}"]
  description             = each.value.description
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = each.value.recovery_window_in_days
}

resource "aws_secretsmanager_secret_version" "this" {
  for_each = var.secrets

  secret_id = aws_secretsmanager_secret.this[each.key].id

  secret_string = (
    each.value.generate_password
    ? random_password.this[each.key].result
    : sensitive(each.value.secret_string)
  )

  lifecycle {
    # Once a rotation Lambda - or an operator responding to an incident - has
    # replaced the value, OpenTofu must not roll it back to the version it
    # created. Rotating deliberately means running the rotation, not applying.
    ignore_changes = [secret_string]
  }
}

resource "aws_secretsmanager_secret_rotation" "this" {
  for_each = { for purpose, secret in var.secrets : purpose => secret if secret.rotation != null }

  secret_id           = aws_secretsmanager_secret.this[each.key].id
  rotation_lambda_arn = each.value.rotation.lambda_arn

  rotation_rules {
    automatically_after_days = each.value.rotation.automatically_after_days
  }

  depends_on = [aws_secretsmanager_secret_version.this]
}
