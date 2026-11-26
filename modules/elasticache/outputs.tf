output "replication_group_id" {
  description = "Replication group identifier, e.g. \"redis-graspcore-dev\"."
  value       = aws_elasticache_replication_group.this.id
}

output "arn" {
  description = "ARN of the replication group."
  value       = aws_elasticache_replication_group.this.arn
}

output "primary_endpoint_address" {
  description = "Primary endpoint hostname - the address for writes."
  value       = aws_elasticache_replication_group.this.primary_endpoint_address
}

output "reader_endpoint_address" {
  description = "Reader endpoint hostname, load-balanced across replicas. Null when the group has no replica."
  value       = aws_elasticache_replication_group.this.reader_endpoint_address
}

output "port" {
  description = "Port the cache listens on."
  value       = aws_elasticache_replication_group.this.port
}

output "security_group_id" {
  description = "ID of the cache security group."
  value       = aws_security_group.this.id
}

output "subnet_group_name" {
  description = "Name of the cache subnet group."
  value       = aws_elasticache_subnet_group.this.name
}

output "log_group_names" {
  description = "Names of the slow-log and engine-log CloudWatch groups."
  value = {
    slow   = aws_cloudwatch_log_group.slow.name
    engine = aws_cloudwatch_log_group.engine.name
  }
}
