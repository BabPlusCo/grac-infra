output "prefix" {
  description = "The client-environment tail shared by every name, e.g. \"graspcore-prod\"."
  value       = local.name_prefix
}

output "names" {
  description = "Map of resource type to fully qualified name, e.g. {\"rds\" = \"rds-graspcore-prod\"}."
  value       = local.names
}

output "names_short" {
  description = "Same map truncated to 32 characters, for services with short identifier limits such as ALB target groups."
  value       = local.names_short
}
