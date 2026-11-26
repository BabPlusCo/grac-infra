output "repository_urls" {
  description = "Map of application to repository URL, the value `docker push` and task definitions use."
  value       = { for application, repository in aws_ecr_repository.this : application => repository.repository_url }
}

output "repository_arns" {
  description = "Map of application to repository ARN, for scoping the ECS execution role's pull permissions."
  value       = { for application, repository in aws_ecr_repository.this : application => repository.arn }
}

output "repository_names" {
  description = "Map of application to repository name, e.g. {\"api\" = \"ecr-app-graspcore-prod\"}."
  value       = { for application, repository in aws_ecr_repository.this : application => repository.name }
}

output "registry_id" {
  description = "Account ID of the registry holding these repositories."
  value       = data.aws_caller_identity.current.account_id
}
