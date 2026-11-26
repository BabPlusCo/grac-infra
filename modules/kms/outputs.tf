output "key_arns" {
  description = "Map of service key to KMS key ARN, e.g. {\"rds\" = \"arn:aws:kms:...\"}."
  value       = { for service, key in aws_kms_key.this : service => key.arn }
  depends_on  = [time_sleep.propagation]
}

output "key_ids" {
  description = "Map of service key to KMS key ID."
  value       = { for service, key in aws_kms_key.this : service => key.key_id }
  depends_on  = [time_sleep.propagation]
}

output "alias_names" {
  description = "Map of service key to alias name, e.g. {\"rds\" = \"alias/kms-rds-graspcore-prod\"}."
  value       = { for service, alias in aws_kms_alias.this : service => alias.name }
  depends_on  = [time_sleep.propagation]
}

output "alias_arns" {
  description = "Map of service key to alias ARN."
  value       = { for service, alias in aws_kms_alias.this : service => alias.arn }
  depends_on  = [time_sleep.propagation]
}
