output "arn" {
  description = "ARN of the load balancer, for WAF association and CloudWatch alarms."
  value       = aws_lb.this.arn
}

output "arn_suffix" {
  description = "ARN suffix of the load balancer, the dimension value CloudWatch metrics use."
  value       = aws_lb.this.arn_suffix
}

output "dns_name" {
  description = "DNS name of the load balancer - the CloudFront origin, and the alias record target."
  value       = aws_lb.this.dns_name
}

output "zone_id" {
  description = "Route 53 hosted zone ID of the load balancer, required by alias records."
  value       = aws_lb.this.zone_id
}

output "name" {
  description = "Name of the load balancer, e.g. \"alb-graspcore-prod\"."
  value       = aws_lb.this.name
}

output "security_group_id" {
  description = "ID of the load balancer security group. The ECS service admits this group on the container port."
  value       = aws_security_group.this.id
}

output "target_group_arn" {
  description = "ARN of the target group the ECS service registers into."
  value       = aws_lb_target_group.this.arn
}

output "target_group_arn_suffix" {
  description = "ARN suffix of the target group, the dimension value CloudWatch metrics use."
  value       = aws_lb_target_group.this.arn_suffix
}

output "https_listener_arn" {
  description = "ARN of the HTTPS listener, or null when no certificate was supplied."
  value       = length(aws_lb_listener.https) > 0 ? aws_lb_listener.https[0].arn : null
}

output "http_listener_arn" {
  description = "ARN of the HTTP listener - a 301 redirect when a certificate is present, the serving listener when it is not."
  value       = aws_lb_listener.http.arn
}

output "listener_port" {
  description = "Port the load balancer actually serves on: 443 with a certificate, 80 without. This is the port a CloudFront origin must be configured for."
  value       = local.listener_port
}

output "https_enabled" {
  description = "Whether the load balancer terminates TLS. False means the edge-to-origin hop is plaintext and the security group must admit CloudFront only."
  value       = local.enable_https
}
