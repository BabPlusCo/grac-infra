# ---------------------------------------------------------------------------
# waf
#
# One web ACL, at whichever scope the caller asks for:
#
#   CLOUDFRONT - the edge ACL. WAF only accepts CLOUDFRONT-scoped resources in
#                us-east-1, so the caller must pass the us_east_1 provider.
#   REGIONAL   - attached to the ALB, in the application's own region.
#
# Rule evaluation order:
#   1  allowed IP set   (unconditional allow, bypasses everything below)
#   2  blocked IP set   (unconditional block)
#   n  managed rule groups, by the priority each declares
#   n  rate-based rule
# ---------------------------------------------------------------------------

module "naming" {
  source      = "../naming"
  client_name = var.client_name
  environment = var.environment

  resource_types = [
    "waf-edge",
    "waf-regional",
    "ipset-allow-edge",
    "ipset-allow-regional",
    "ipset-block-edge",
    "ipset-block-regional",
  ]
}

locals {
  suffix = var.scope == "CLOUDFRONT" ? "edge" : "regional"

  web_acl_name     = module.naming.names["waf-${local.suffix}"]
  allow_set_name   = module.naming.names["ipset-allow-${local.suffix}"]
  block_set_name   = module.naming.names["ipset-block-${local.suffix}"]
  create_allow_set = length(var.allowed_ip_addresses) > 0
  create_block_set = length(var.blocked_ip_addresses) > 0
}

resource "aws_wafv2_ip_set" "allow" {
  count = local.create_allow_set ? 1 : 0

  name               = local.allow_set_name
  description        = "Addresses allowed through ${local.web_acl_name} unconditionally"
  scope              = var.scope
  ip_address_version = "IPV4"
  addresses          = var.allowed_ip_addresses

  tags = {
    Name = local.allow_set_name
  }
}

resource "aws_wafv2_ip_set" "block" {
  count = local.create_block_set ? 1 : 0

  name               = local.block_set_name
  description        = "Addresses refused by ${local.web_acl_name}"
  scope              = var.scope
  ip_address_version = "IPV4"
  addresses          = var.blocked_ip_addresses

  tags = {
    Name = local.block_set_name
  }
}

resource "aws_wafv2_web_acl" "this" {
  name        = local.web_acl_name
  description = "${local.suffix} web ACL for ${var.client_name}-${var.environment}"
  scope       = var.scope

  default_action {
    dynamic "allow" {
      for_each = var.default_action == "allow" ? [1] : []
      content {}
    }

    dynamic "block" {
      for_each = var.default_action == "block" ? [1] : []
      content {}
    }
  }

  dynamic "rule" {
    for_each = local.create_allow_set ? [1] : []

    content {
      name     = "allow-listed-addresses"
      priority = 0

      action {
        allow {}
      }

      statement {
        ip_set_reference_statement {
          arn = aws_wafv2_ip_set.allow[0].arn
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.web_acl_name}-allow-list"
        sampled_requests_enabled   = true
      }
    }
  }

  dynamic "rule" {
    for_each = local.create_block_set ? [1] : []

    content {
      name     = "block-listed-addresses"
      priority = 1

      action {
        block {}
      }

      statement {
        ip_set_reference_statement {
          arn = aws_wafv2_ip_set.block[0].arn
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.web_acl_name}-block-list"
        sampled_requests_enabled   = true
      }
    }
  }

  dynamic "rule" {
    for_each = { for group in var.managed_rule_groups : group.name => group }

    content {
      name     = rule.value.name
      priority = rule.value.priority

      override_action {
        dynamic "count" {
          for_each = rule.value.count_override ? [1] : []
          content {}
        }

        dynamic "none" {
          for_each = rule.value.count_override ? [] : [1]
          content {}
        }
      }

      statement {
        managed_rule_group_statement {
          name        = rule.value.name
          vendor_name = rule.value.vendor_name

          dynamic "rule_action_override" {
            for_each = toset(rule.value.excluded_rules)

            content {
              name = rule_action_override.value

              action_to_use {
                count {}
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = replace(rule.value.name, "/[^0-9A-Za-z_-]/", "-")
        sampled_requests_enabled   = true
      }
    }
  }

  rule {
    name     = "rate-limit-per-ip"
    priority = var.rate_limit_priority

    action {
      dynamic "block" {
        for_each = var.rate_limit_count_only ? [] : [1]
        content {}
      }

      dynamic "count" {
        for_each = var.rate_limit_count_only ? [1] : []
        content {}
      }
    }

    statement {
      rate_based_statement {
        limit              = var.rate_limit
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.web_acl_name}-rate-limit"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = local.web_acl_name
    sampled_requests_enabled   = true
  }

  tags = {
    Name = local.web_acl_name
  }
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "aws-waf-logs-${local.web_acl_name}"
  retention_in_days = var.log_retention_in_days
  kms_key_id        = var.log_kms_key_arn
}

resource "aws_wafv2_web_acl_logging_configuration" "this" {
  resource_arn            = aws_wafv2_web_acl.this.arn
  log_destination_configs = [aws_cloudwatch_log_group.this.arn]

  dynamic "redacted_fields" {
    for_each = toset(var.redacted_log_fields)

    content {
      single_header {
        name = redacted_fields.value
      }
    }
  }
}
