output "web_acl_arn" {
  description = "ARN of the web ACL. Pass the REGIONAL one to the alb module."
  value       = aws_wafv2_web_acl.this.arn
}

output "web_acl_id" {
  description = "ID of the web ACL."
  value       = aws_wafv2_web_acl.this.id
}

output "web_acl_name" {
  description = "Name of the web ACL, e.g. \"waf-regional-graspcore-dev\"."
  value       = aws_wafv2_web_acl.this.name
}

output "web_acl_capacity" {
  description = "WCUs consumed by the rules in this ACL."
  value       = aws_wafv2_web_acl.this.capacity
}

output "log_group_name" {
  description = "Name of the WAF log group."
  value       = aws_cloudwatch_log_group.this.name
}

output "allow_ip_set_arn" {
  description = "ARN of the allow-list IP set, or null when no addresses were supplied."
  value       = length(aws_wafv2_ip_set.allow) > 0 ? aws_wafv2_ip_set.allow[0].arn : null
}

output "block_ip_set_arn" {
  description = "ARN of the block-list IP set, or null when no addresses were supplied."
  value       = length(aws_wafv2_ip_set.block) > 0 ? aws_wafv2_ip_set.block[0].arn : null
}
