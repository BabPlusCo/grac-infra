output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.this.id
}

output "vpc_arn" {
  description = "ARN of the VPC."
  value       = aws_vpc.this.arn
}

output "vpc_cidr_block" {
  description = "IPv4 CIDR block of the VPC."
  value       = aws_vpc.this.cidr_block
}

output "availability_zones" {
  description = "Availability zones the VPC spans."
  value       = local.azs
}

output "public_subnet_ids" {
  description = "IDs of the public subnets, for the ALB."
  value       = [for az in local.azs : aws_subnet.public[az].id]
}

output "app_subnet_ids" {
  description = "IDs of the private application subnets, for ECS tasks."
  value       = [for az in local.azs : aws_subnet.app[az].id]
}

output "data_subnet_ids" {
  description = "IDs of the isolated data subnets, for RDS and ElastiCache."
  value       = [for az in local.azs : aws_subnet.data[az].id]
}

output "public_subnet_cidrs" {
  description = "CIDR blocks of the public subnets."
  value       = [for az in local.azs : aws_subnet.public[az].cidr_block]
}

output "app_subnet_cidrs" {
  description = "CIDR blocks of the application subnets, for database security group rules."
  value       = [for az in local.azs : aws_subnet.app[az].cidr_block]
}

output "data_subnet_cidrs" {
  description = "CIDR blocks of the data subnets."
  value       = [for az in local.azs : aws_subnet.data[az].cidr_block]
}

output "internet_gateway_id" {
  description = "ID of the internet gateway."
  value       = aws_internet_gateway.this.id
}

output "nat_gateway_ids" {
  description = "IDs of the NAT gateways, keyed by availability zone."
  value       = { for az, nat in aws_nat_gateway.this : az => nat.id }
}

output "nat_public_ips" {
  description = "Elastic IPs of the NAT gateways - the addresses this environment egresses from, for third-party allowlists."
  value       = { for az, eip in aws_eip.nat : az => eip.public_ip }
}

output "public_route_table_id" {
  description = "ID of the public route table."
  value       = aws_route_table.public.id
}

output "app_route_table_ids" {
  description = "IDs of the application route tables, keyed by availability zone."
  value       = { for az, rt in aws_route_table.app : az => rt.id }
}

output "data_route_table_id" {
  description = "ID of the isolated data route table."
  value       = aws_route_table.data.id
}

output "s3_gateway_endpoint_id" {
  description = "ID of the S3 gateway VPC endpoint."
  value       = aws_vpc_endpoint.s3.id
}

output "interface_endpoint_ids" {
  description = "IDs of the interface VPC endpoints, keyed by service short name."
  value       = { for service, endpoint in aws_vpc_endpoint.interface : service => endpoint.id }
}

output "vpc_endpoint_security_group_id" {
  description = "ID of the security group fronting the interface endpoints, or null when none were created."
  value       = length(var.interface_endpoint_services) > 0 ? aws_security_group.vpc_endpoints[0].id : null
}

output "default_security_group_id" {
  description = "ID of the default security group, which this module strips of all rules."
  value       = aws_default_security_group.this.id
}

output "flow_log_group_name" {
  description = "Name of the flow log CloudWatch log group, or null when flow logs go to S3."
  value       = local.create_cloudwatch_flow_logs ? aws_cloudwatch_log_group.flow_log[0].name : null
}
