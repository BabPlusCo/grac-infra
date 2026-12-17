# ---------------------------------------------------------------------------
# s3
#
# Buckets keyed by purpose. Every bucket, without exception, gets:
#
#   - Block Public Access, all four settings on
#   - default encryption (SSE-KMS with a CMK, or SSE-S3 where an AWS service
#     cannot use one)
#   - bucket-owner-enforced object ownership, which disables ACLs entirely
#   - a bucket policy denying any request that did not arrive over TLS
#
# Those are security controls rather than environment choices, so they are not
# variables. Everything else - versioning, lifecycle, CORS, who may read - is.
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

# The ELB service in regions launched before August 2022 - eu-central-1
# included - writes access logs as a per-region AWS-owned account rather than
# through a service principal. The data source resolves that account, so no
# account ID is written literally.
data "aws_elb_service_account" "current" {
  count = length([for bucket in var.buckets : bucket if bucket.alb_log_delivery]) > 0 ? 1 : 0
}

module "naming" {
  source         = "../naming"
  client_name    = var.client_name
  environment    = var.environment
  resource_types = [for purpose in keys(var.buckets) : "s3-${purpose}"]
}

resource "random_id" "bucket_suffix" {
  count = var.bucket_name_suffix_strategy == "random" ? 1 : 0

  byte_length = 4
}

locals {
  # Bucket names are globally unique across all of AWS, so the convention name
  # carries a suffix: s3-media-graspcore-prod-123456789012.
  bucket_suffix = (
    var.bucket_name_suffix_strategy == "random"
    ? random_id.bucket_suffix[0].hex
    : data.aws_caller_identity.current.account_id
  )

  bucket_names = {
    for purpose, _ in var.buckets :
    purpose => "${module.naming.names["s3-${purpose}"]}-${local.bucket_suffix}"
  }

  # Buckets that another bucket in this call sends server access logs to; they
  # need a policy statement for the S3 logging principal.
  access_log_target_keys = toset([
    for bucket in var.buckets : bucket.logging.target_bucket_key if bucket.logging != null
  ])
}

resource "aws_s3_bucket" "this" {
  for_each = var.buckets

  bucket        = local.bucket_names[each.key]
  force_destroy = each.value.force_destroy

  tags = {
    Name = local.bucket_names[each.key]
  }

  lifecycle {
    precondition {
      condition     = length(local.bucket_names[each.key]) <= 63
      error_message = "Bucket name ${local.bucket_names[each.key]} exceeds the 63 character S3 limit; shorten the bucket key or the client name."
    }
  }
}

# AWS FSBP S3.1/S3.8, CIS 2.1.5.
resource "aws_s3_bucket_public_access_block" "this" {
  for_each = var.buckets

  bucket = aws_s3_bucket.this[each.key].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# BucketOwnerEnforced disables ACLs outright: object ownership can no longer be
# split from the bucket, and no ACL can grant public access.
resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = var.buckets

  bucket = aws_s3_bucket.this[each.key].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = var.buckets

  bucket = aws_s3_bucket.this[each.key].id

  versioning_configuration {
    status = each.value.versioning_enabled ? "Enabled" : "Suspended"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = var.buckets

  bucket = aws_s3_bucket.this[each.key].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = each.value.kms_key_arn != null ? "aws:kms" : "AES256"
      kms_master_key_id = each.value.kms_key_arn
    }

    # Bucket keys cut KMS request charges by up to 99% on write-heavy buckets
    # by caching a short-lived data key at the bucket level.
    bucket_key_enabled = each.value.kms_key_arn != null
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  for_each = { for purpose, bucket in var.buckets : purpose => bucket if length(bucket.lifecycle_rules) > 0 }

  bucket = aws_s3_bucket.this[each.key].id

  dynamic "rule" {
    for_each = each.value.lifecycle_rules

    content {
      id     = rule.value.id
      status = rule.value.enabled ? "Enabled" : "Disabled"

      filter {
        prefix = rule.value.prefix
      }

      dynamic "abort_incomplete_multipart_upload" {
        for_each = rule.value.abort_incomplete_multipart_upload_days != null ? [rule.value.abort_incomplete_multipart_upload_days] : []

        content {
          days_after_initiation = abort_incomplete_multipart_upload.value
        }
      }

      dynamic "transition" {
        for_each = rule.value.transitions

        content {
          days          = transition.value.days
          storage_class = transition.value.storage_class
        }
      }

      dynamic "expiration" {
        for_each = rule.value.expiration_days != null ? [rule.value.expiration_days] : []

        content {
          days = expiration.value
        }
      }

      dynamic "noncurrent_version_transition" {
        for_each = rule.value.noncurrent_version_transitions

        content {
          noncurrent_days = noncurrent_version_transition.value.days
          storage_class   = noncurrent_version_transition.value.storage_class
        }
      }

      dynamic "noncurrent_version_expiration" {
        for_each = rule.value.noncurrent_version_expiration_days != null ? [rule.value.noncurrent_version_expiration_days] : []

        content {
          noncurrent_days           = noncurrent_version_expiration.value
          newer_noncurrent_versions = rule.value.newer_noncurrent_versions
        }
      }
    }
  }

  # Without this, the first plan after a bucket is created can race the
  # versioning configuration and reject noncurrent-version rules.
  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_logging" "this" {
  for_each = { for purpose, bucket in var.buckets : purpose => bucket if bucket.logging != null }

  bucket        = aws_s3_bucket.this[each.key].id
  target_bucket = aws_s3_bucket.this[each.value.logging.target_bucket_key].id
  target_prefix = each.value.logging.target_prefix
}

resource "aws_s3_bucket_cors_configuration" "this" {
  for_each = { for purpose, bucket in var.buckets : purpose => bucket if length(bucket.cors_rules) > 0 }

  bucket = aws_s3_bucket.this[each.key].id

  dynamic "cors_rule" {
    for_each = each.value.cors_rules

    content {
      allowed_headers = cors_rule.value.allowed_headers
      allowed_methods = cors_rule.value.allowed_methods
      allowed_origins = cors_rule.value.allowed_origins
      expose_headers  = cors_rule.value.expose_headers
      max_age_seconds = cors_rule.value.max_age_seconds
    }
  }
}

# ---------------------------------------------------------------------------
# Bucket policies
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "bucket" {
  for_each = var.buckets

  # AWS FSBP S3.5. The wildcard principal is on a Deny, which is what makes it
  # a control rather than a grant.
  statement {
    sid    = "DenyNonTLSRequests"
    effect = "Deny"

    principals {
      type        = "AWS"
      identifiers = ["*"]
    }

    actions = ["s3:*"]

    resources = [
      aws_s3_bucket.this[each.key].arn,
      "${aws_s3_bucket.this[each.key].arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  dynamic "statement" {
    for_each = each.value.deny_unencrypted_uploads ? [1] : []

    content {
      sid    = "DenyUnencryptedObjectUploads"
      effect = "Deny"

      principals {
        type        = "AWS"
        identifiers = ["*"]
      }

      actions   = ["s3:PutObject"]
      resources = ["${aws_s3_bucket.this[each.key].arn}/*"]

      condition {
        test     = "StringNotEquals"
        variable = "s3:x-amz-server-side-encryption"
        values   = [each.value.kms_key_arn != null ? "aws:kms" : "AES256"]
      }
    }
  }

  # CloudFront Origin Access Control. Scoping to the distribution ARN is
  # tighter, but creates a dependency cycle when the distribution's own origin
  # is this bucket; falling back to the account closes the cross-account path
  # while keeping the graph acyclic.
  dynamic "statement" {
    for_each = each.value.cloudfront_oac_read != null ? [each.value.cloudfront_oac_read] : []

    content {
      sid    = "AllowCloudFrontOACRead"
      effect = "Allow"

      principals {
        type        = "Service"
        identifiers = ["cloudfront.amazonaws.com"]
      }

      actions   = ["s3:GetObject"]
      resources = [for pattern in statement.value.path_patterns : "${aws_s3_bucket.this[each.key].arn}/${pattern}"]

      condition {
        test     = length(statement.value.distribution_arns) > 0 ? "ArnLike" : "StringEquals"
        variable = length(statement.value.distribution_arns) > 0 ? "AWS:SourceArn" : "AWS:SourceAccount"
        values = (
          length(statement.value.distribution_arns) > 0
          ? statement.value.distribution_arns
          : [data.aws_caller_identity.current.account_id]
        )
      }
    }
  }

  dynamic "statement" {
    for_each = each.value.alb_log_delivery ? [1] : []

    content {
      sid    = "AllowELBAccessLogDelivery"
      effect = "Allow"

      principals {
        type        = "AWS"
        identifiers = [data.aws_elb_service_account.current[0].arn]
      }

      actions   = ["s3:PutObject"]
      resources = ["${aws_s3_bucket.this[each.key].arn}/*"]
    }
  }

  # Newer regions and the connection-log path use a service principal instead
  # of the regional ELB account; both statements are needed for portability.
  dynamic "statement" {
    for_each = each.value.alb_log_delivery ? [1] : []

    content {
      sid    = "AllowELBLogDeliveryServicePrincipal"
      effect = "Allow"

      principals {
        type        = "Service"
        identifiers = ["logdelivery.elasticloadbalancing.amazonaws.com"]
      }

      actions   = ["s3:PutObject"]
      resources = ["${aws_s3_bucket.this[each.key].arn}/*"]

      condition {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }
    }
  }

  # CloudFront standard logging v2 and VPC flow logs delivered to S3.
  dynamic "statement" {
    for_each = each.value.aws_log_delivery ? [1] : []

    content {
      sid    = "AllowAWSLogDelivery"
      effect = "Allow"

      principals {
        type        = "Service"
        identifiers = ["delivery.logs.amazonaws.com"]
      }

      actions = [
        "s3:PutObject",
        "s3:GetBucketAcl",
        "s3:ListBucket",
      ]

      resources = [
        aws_s3_bucket.this[each.key].arn,
        "${aws_s3_bucket.this[each.key].arn}/*",
      ]

      condition {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }
    }
  }

  dynamic "statement" {
    for_each = contains(local.access_log_target_keys, each.key) ? [1] : []

    content {
      sid    = "AllowS3ServerAccessLogDelivery"
      effect = "Allow"

      principals {
        type        = "Service"
        identifiers = ["logging.s3.amazonaws.com"]
      }

      actions   = ["s3:PutObject"]
      resources = ["${aws_s3_bucket.this[each.key].arn}/*"]

      condition {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }
    }
  }

  dynamic "statement" {
    for_each = length(each.value.reader_role_arns) > 0 ? [1] : []

    content {
      sid    = "AllowRead"
      effect = "Allow"

      principals {
        type        = "AWS"
        identifiers = each.value.reader_role_arns
      }

      actions = [
        "s3:GetObject",
        "s3:GetObjectVersion",
        "s3:ListBucket",
      ]

      resources = [
        aws_s3_bucket.this[each.key].arn,
        "${aws_s3_bucket.this[each.key].arn}/*",
      ]
    }
  }

  dynamic "statement" {
    for_each = length(each.value.writer_role_arns) > 0 ? [1] : []

    content {
      sid    = "AllowReadWrite"
      effect = "Allow"

      principals {
        type        = "AWS"
        identifiers = each.value.writer_role_arns
      }

      actions = [
        "s3:GetObject",
        "s3:GetObjectVersion",
        "s3:ListBucket",
        "s3:PutObject",
        "s3:DeleteObject",
        "s3:AbortMultipartUpload",
      ]

      resources = [
        aws_s3_bucket.this[each.key].arn,
        "${aws_s3_bucket.this[each.key].arn}/*",
      ]
    }
  }
}

resource "aws_s3_bucket_policy" "this" {
  for_each = var.buckets

  bucket = aws_s3_bucket.this[each.key].id
  policy = data.aws_iam_policy_document.bucket[each.key].json

  # Block Public Access evaluates the policy as it is written; applying it
  # first avoids a window in which a policy could be rejected or, worse,
  # accepted while public access is still permitted.
  depends_on = [aws_s3_bucket_public_access_block.this]
}
