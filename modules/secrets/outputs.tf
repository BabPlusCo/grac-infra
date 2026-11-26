output "secret_arns" {
  description = "Map of secret purpose to ARN. This is the value ECS task definitions reference in their `secrets` block."
  value       = { for purpose, secret in aws_secretsmanager_secret.this : purpose => secret.arn }
}

output "secret_names" {
  description = "Map of secret purpose to name, e.g. {\"redis-auth\" = \"secret-redis-auth-graspcore-prod\"}."
  value       = { for purpose, secret in aws_secretsmanager_secret.this : purpose => secret.name }
}

output "secret_values" {
  description = "Map of secret purpose to plaintext value. Consume this only where a resource genuinely needs the value at apply time, such as the ElastiCache AUTH token; prefer passing secret_arns so the value is resolved at runtime instead."
  value       = { for purpose, version in aws_secretsmanager_secret_version.this : purpose => version.secret_string }
  sensitive   = true
}
