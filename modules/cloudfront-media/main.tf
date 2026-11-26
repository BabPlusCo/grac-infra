# ---------------------------------------------------------------------------
# cloudfront-media
#
# Serves the private media bucket over HTTPS. The bucket stays closed to the
# public; CloudFront reads it with a signed Origin Access Control request. The
# caller grants that read in the bucket policy and the KMS key policy.
#
# Objects are readable by anyone who knows their URL, which matches the app's
# behaviour with a local "public" disk. Do not put private files in this bucket.
# ---------------------------------------------------------------------------

module "naming" {
  source         = "../naming"
  client_name    = var.client_name
  environment    = var.environment
  resource_types = ["cf-media", "oac-media"]
}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

data "aws_cloudfront_response_headers_policy" "security" {
  name = "Managed-SecurityHeadersPolicy"
}

resource "aws_cloudfront_origin_access_control" "this" {
  name                              = module.naming.names["oac-media"]
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "this" {
  enabled         = true
  comment         = module.naming.names["cf-media"]
  price_class     = var.price_class
  http_version    = "http2and3"
  is_ipv6_enabled = true
  aliases         = var.aliases

  origin {
    origin_id                = "media"
    domain_name              = var.origin_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.this.id
  }

  default_cache_behavior {
    target_origin_id           = "media"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.optimized.id
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.security.id
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = var.acm_certificate_arn == null
    acm_certificate_arn            = var.acm_certificate_arn
    ssl_support_method             = var.acm_certificate_arn == null ? null : "sni-only"
    minimum_protocol_version       = var.acm_certificate_arn == null ? null : "TLSv1.2_2021"
  }

  tags = {
    Name = module.naming.names["cf-media"]
  }
}
