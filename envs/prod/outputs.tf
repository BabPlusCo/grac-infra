output "account_id" {
  value = data.aws_caller_identity.current.account_id
}

output "region" {
  value = var.aws_region
}

output "public_app_url" {
  description = "Effective APP_URL (custom domain or ALB DNS)."
  value       = local.public_app_url
}

output "alb_dns_name" {
  description = "Load balancer DNS — use until Route53 is configured."
  value       = module.alb.dns_name
}

output "alb_zone_id" {
  value = module.alb.zone_id
}

output "dns_records_to_create" {
  description = "Route53 records to create manually once domain and ACM cert exist."
  value = length(local.public_app_hostnames) > 0 ? [
    for hostname in local.public_app_hostnames : {
      name        = hostname
      type        = "A (alias)"
      target      = module.alb.dns_name
      zone_id     = module.alb.zone_id
      description = "Alias to the ALB."
    }
  ] : []
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "app_subnet_ids" {
  value = module.vpc.app_subnet_ids
}

output "ecr_repository_urls" {
  value = module.ecr.repository_urls
}

output "ecs_cluster_name" {
  value = module.ecs_cluster.cluster_name
}

output "ecs_service_names" {
  value = {
    web    = module.ecs_web.service_name
    worker = module.ecs_worker.service_name
  }
}

output "rds_address" {
  value = module.rds.address
}

output "database_url_secret_arn" {
  value = aws_secretsmanager_secret.database_url.arn
}

output "redis_primary_endpoint" {
  value = module.elasticache.primary_endpoint_address
}

output "media_bucket_name" {
  value = module.s3.bucket_ids["media"]
}

output "scheduler_rule_name" {
  value = module.scheduler.rule_name
}

output "scheduler_log_group_name" {
  value = module.scheduler.log_group_name
}

output "scheduler_task_definition_family" {
  value = module.scheduler.task_definition_family
}

output "pipeline_name" {
  value = try(module.pipeline[0].pipeline_name, null)
}

output "codebuild_project_name" {
  value = try(module.pipeline[0].codebuild_project_name, null)
}

output "manual_setup_checklist" {
  description = "Resources that must be created or updated outside this apply."
  value = {
    state_backend          = "S3 bucket s3-tfstate-graspcore-${var.environment}-${var.account_id} + DynamoDB dynamodb-lock-graspcore-${var.environment}"
    aws_cli_profile        = "graspcore-${var.environment} for account ${var.account_id}"
    acm_certificate        = var.alb_certificate_arn == null ? "REQUEST_OR_IMPORT — then set alb_certificate_arn in terraform.tfvars" : "configured"
    dns_cloudflare         = length(local.public_app_hostnames) > 0 ? "Client Cloudflare — point hostnames to ALB (see dns_records_to_create for target DNS name)" : "PENDING — set public_app_url_override and public_app_hostnames when domain is chosen"
    codeconnections        = var.pipeline_enabled ? "configured" : "Create GitHub connection — replace pipeline_source_connection_arn, repo id, set pipeline_enabled=true"
    bootstrap_docker_image = "Push initial image to ECR as ${var.app_image_tag} before ECS services become healthy"
    first_admin_user       = "After migrate run: php artisan platform:make-super-admin <email>"
  }
}

output "media_base_url" {
  description = "Base URL browsers load media from (AWS_URL)."
  value       = module.cloudfront_media.base_url
}

output "media_bucket" {
  value = module.s3.bucket_ids["media"]
}
