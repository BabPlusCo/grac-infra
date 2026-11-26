output "service_name" {
  description = "Name of the ECS service."
  value       = local.ecs_service.name
}

output "service_arn" {
  description = "ARN of the ECS service."
  value       = local.ecs_service.id
}

output "security_group_id" {
  description = "ID of the task security group."
  value       = aws_security_group.this.id
}

output "task_definition_arn" {
  value = local.task_definition_arn
}

output "task_definition_family" {
  description = "ECS task definition family name. Pipeline passes this to describe-task-definition to resolve the latest ACTIVE revision."
  value       = module.naming.names["ecs-task-${var.service_key}"]
}

output "log_group_name" {
  value = aws_cloudwatch_log_group.app.name
}

output "execution_role_arn" {
  value = aws_iam_role.execution.arn
}

output "task_role_arn" {
  value = aws_iam_role.task.arn
}
