output "instance_id" {
  value = aws_db_instance.this.id
}

output "instance_identifier" {
  description = "DB instance identifier for CloudWatch dimensions."
  value       = aws_db_instance.this.identifier
}

output "address" {
  description = "Primary endpoint hostname."
  value       = aws_db_instance.this.address
}

output "port" {
  value = aws_db_instance.this.port
}

output "database_name" {
  value = var.database_name
}

output "security_group_id" {
  value = aws_security_group.this.id
}

output "cloudwatch_log_group_names" {
  description = "CloudWatch log groups for exported RDS logs (when retention is managed)."
  value       = [for lg in aws_cloudwatch_log_group.rds : lg.name]
}
