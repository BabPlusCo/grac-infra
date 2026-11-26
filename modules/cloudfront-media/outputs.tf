output "distribution_id" {
  value = aws_cloudfront_distribution.this.id
}

output "distribution_arn" {
  value = aws_cloudfront_distribution.this.arn
}

output "domain_name" {
  description = "The *.cloudfront.net domain."
  value       = aws_cloudfront_distribution.this.domain_name
}

output "base_url" {
  description = "Base URL browsers use for media: the first alias, else the CloudFront domain."
  value       = "https://${length(var.aliases) > 0 ? var.aliases[0] : aws_cloudfront_distribution.this.domain_name}"
}
