output "pipeline_name" {
  description = "Name of the CodePipeline."
  value       = aws_codepipeline.this.name
}

output "pipeline_arn" {
  description = "ARN of the CodePipeline."
  value       = aws_codepipeline.this.arn
}

output "codebuild_project_name" {
  description = "Name of the CodeBuild project."
  value       = aws_codebuild_project.this.name
}

output "codebuild_project_arn" {
  description = "ARN of the CodeBuild project."
  value       = aws_codebuild_project.this.arn
}

output "artifact_bucket_name" {
  description = "S3 bucket holding pipeline artifacts."
  value       = module.artifacts.bucket_ids["pipeline-artifacts"]
}

output "log_group_name" {
  description = "CloudWatch log group for build output."
  value       = aws_cloudwatch_log_group.codebuild.name
}

output "source_branch" {
  description = "Branch whose pushes trigger this pipeline."
  value       = var.source_branch
}
