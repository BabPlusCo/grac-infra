output "cluster_id" { value = aws_ecs_cluster.this.id }
output "cluster_arn" { value = aws_ecs_cluster.this.arn }
output "cluster_name" { value = aws_ecs_cluster.this.name }
output "exec_log_group_name" { value = aws_cloudwatch_log_group.exec.name }
output "exec_log_group_arn" { value = aws_cloudwatch_log_group.exec.arn }
