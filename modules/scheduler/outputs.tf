output "rule_name" {
  value = try(aws_cloudwatch_event_rule.scheduler[0].name, null)
}

output "rule_arn" {
  value = try(aws_cloudwatch_event_rule.scheduler[0].arn, null)
}

output "eventbridge_role_arn" {
  value = try(aws_iam_role.eventbridge_ecs[0].arn, null)
}

output "task_definition_family" {
  description = "ECS task definition family for scheduler tasks. Pipeline registers new revisions here after deploys."
  value       = module.naming.names["ecs-task-scheduler"]
}

output "task_definition_arn" {
  value = try(aws_ecs_task_definition.scheduler[0].arn, null)
}

output "log_group_name" {
  value = try(aws_cloudwatch_log_group.scheduler[0].name, null)
}

output "security_group_id" {
  value = try(aws_security_group.scheduler[0].id, null)
}

output "execution_role_arn" {
  value = try(aws_iam_role.execution[0].arn, null)
}

output "task_role_arn" {
  value = try(aws_iam_role.task[0].arn, null)
}
