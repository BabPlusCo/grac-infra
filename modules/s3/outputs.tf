output "bucket_ids" {
  description = "Map of bucket purpose to bucket name, e.g. {\"uploads\" = \"s3-media-graspcore-prod-123456789012\"}."
  value       = { for purpose, bucket in aws_s3_bucket.this : purpose => bucket.id }
}

output "bucket_arns" {
  description = "Map of bucket purpose to bucket ARN."
  value       = { for purpose, bucket in aws_s3_bucket.this : purpose => bucket.arn }
}

output "bucket_domain_names" {
  description = "Map of bucket purpose to global domain name."
  value       = { for purpose, bucket in aws_s3_bucket.this : purpose => bucket.bucket_domain_name }
}

output "bucket_regional_domain_names" {
  description = "Map of bucket purpose to regional domain name - the value CloudFront origins must use."
  value       = { for purpose, bucket in aws_s3_bucket.this : purpose => bucket.bucket_regional_domain_name }
}

output "bucket_hosted_zone_ids" {
  description = "Map of bucket purpose to Route 53 hosted zone ID, for alias records pointing at a bucket."
  value       = { for purpose, bucket in aws_s3_bucket.this : purpose => bucket.hosted_zone_id }
}
