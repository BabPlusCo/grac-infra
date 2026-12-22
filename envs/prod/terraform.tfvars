# ---------------------------------------------------------------------------
# GraspCore (grac) — prod (account 520569937554, eu-central-1)
# ---------------------------------------------------------------------------

client_name = "graspcore"
client_tag  = "graspcore"
environment = "prod"
project     = "graspcore"
aws_apn_id  = "pc:aed2ih1jakz51oydwep7j0ay8"

account_id           = "520569937554"
deployment_role_name = null
aws_region           = "eu-central-1"
aws_profile          = "graspcore-prod"

# ---------------------------------------------------------------------------
# KMS
# ---------------------------------------------------------------------------

kms_deletion_window_in_days = 30
kms_rotation_period_in_days = 365

# ---------------------------------------------------------------------------
# Networking — 3 AZs, 1 NAT per AZ, 10.110.0.0/16
# ---------------------------------------------------------------------------

vpc_cidr                = "10.110.0.0/16"
availability_zone_count = 3

public_subnet_cidrs = ["10.110.0.0/24", "10.110.1.0/24", "10.110.2.0/24"]
app_subnet_cidrs    = ["10.110.10.0/24", "10.110.11.0/24", "10.110.12.0/24"]
data_subnet_cidrs   = ["10.110.20.0/24", "10.110.21.0/24", "10.110.22.0/24"]

nat_gateway_count = 3

interface_endpoint_services = [
  "ecr.api",
  "ecr.dkr",
  "logs",
  "secretsmanager",
  "ssmmessages",
  "kms",
  "email", # SES API (app mail)
]

interface_endpoint_az_count = 2
flow_log_destination_type   = "cloud-watch-logs"
flow_log_traffic_type       = "REJECT"
log_retention_in_days       = 365
https_egress_cidr_blocks    = ["0.0.0.0/0"]

# ---------------------------------------------------------------------------
# S3
# ---------------------------------------------------------------------------

bucket_name_suffix_strategy = "account_id"
s3_force_destroy            = false
s3_log_expiration_days      = 365

# ---------------------------------------------------------------------------
# Media CDN — default *.cloudfront.net domain; for a custom media hostname set
# the alias plus a certificate issued in us-east-1
# ---------------------------------------------------------------------------

media_cdn_price_class     = "PriceClass_200" # includes the Middle East
media_cdn_aliases         = ["media.graspcore.com"]
media_cdn_certificate_arn = "arn:aws:acm:us-east-1:520569937554:certificate/8a6ad9d2-6c1b-4f45-961b-083a00cf7f3a"

# ---------------------------------------------------------------------------
# Secrets
# ---------------------------------------------------------------------------

secret_recovery_window_in_days = 30
db_master_password_length      = 32
redis_auth_token_length        = 32

# ---------------------------------------------------------------------------
# RDS MariaDB — Multi-AZ, large
# ---------------------------------------------------------------------------

db_engine_version          = "10.11"
db_parameter_group_family  = "mariadb10.11"
db_database_name           = "grac"
db_master_username         = "gracadmin"
db_instance_class          = "db.t4g.medium"
db_allocated_storage       = 50
db_max_allocated_storage   = 500
db_backup_retention_period = 35
db_backup_window           = "02:00-03:00"
db_maintenance_window      = "sun:04:00-sun:05:00"
db_deletion_protection     = true
db_skip_final_snapshot     = false
db_apply_immediately       = false
db_multi_az                = true

db_enabled_cloudwatch_logs_exports = ["error", "slowquery"]
db_parameters = [
  {
    name  = "log_slow_query"
    value = "1"
  },
  {
    name  = "log_slow_query_time"
    value = "2"
  },
  {
    name  = "log_output"
    value = "FILE"
  },
  {
    # Reject non-TLS client connections (dynamic parameter, no reboot).
    name  = "require_secure_transport"
    value = "1"
  },
]

# ---------------------------------------------------------------------------
# Redis — Multi-AZ with failover, large
# ---------------------------------------------------------------------------

redis_engine_version             = "7.1"
redis_parameter_group_family     = "redis7"
redis_node_type                  = "cache.t4g.medium"
redis_num_cache_clusters         = 2
redis_automatic_failover_enabled = true
redis_multi_az_enabled           = true
redis_snapshot_retention_limit   = 7
redis_snapshot_window            = "03:00-04:00"
redis_maintenance_window         = "sun:05:00-sun:06:00"
redis_apply_immediately          = false
redis_auto_minor_version_upgrade = true

redis_parameters = [
  {
    name  = "maxmemory-policy"
    value = "allkeys-lru"
  },
]

# ---------------------------------------------------------------------------
# ECR
# ---------------------------------------------------------------------------

ecr_image_tag_mutability  = "MUTABLE"
ecr_force_delete          = false
ecr_untagged_expiry_days  = 7
ecr_tagged_image_count    = 10
ecr_tagged_image_prefixes = ["prod", "v", "bootstrap"]
app_image_tag             = "prod-bootstrap"

# ---------------------------------------------------------------------------
# ALB — MANUAL: once the domain is chosen, request an ACM cert and set alb_certificate_arn
# ---------------------------------------------------------------------------

alb_certificate_arn = "arn:aws:acm:eu-central-1:520569937554:certificate/9926350e-c05b-4201-b90d-b1c3cfbb1c6d"

alb_additional_certificate_arns = []

alb_ssl_policy           = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
alb_idle_timeout         = 60
alb_deregistration_delay = 30
alb_deletion_protection  = true

# Public: certificate and domain exist. Port 80 stays open only to answer with a
# redirect to HTTPS; requests for any host other than the allowed ones get a 403.
alb_https_ingress_cidr_blocks = ["0.0.0.0/0"]
alb_http_ingress_cidr_blocks  = ["0.0.0.0/0"]

alb_health_check = {
  path                = "/up"
  matcher             = "200-399"
  interval_seconds    = 30
  timeout_seconds     = 5
  healthy_threshold   = 2
  unhealthy_threshold = 3
}

# MANUAL: set both once the domain is chosen (until then the ALB DNS name is used)
public_app_url_override = "https://graspcore.com"
public_app_hostnames    = ["graspcore.com", "www.graspcore.com"]

# ---------------------------------------------------------------------------
# ECS — web 3-6 tasks, worker 2-4 tasks (CPU target tracking). The tasks run the image tagged app_image_tag.

task_cpu         = 1024
task_memory      = 2048
cpu_architecture = "X86_64"

ecs_web_desired_count = 3
ecs_web_min_capacity  = 3
ecs_web_max_capacity  = 6

ecs_worker_desired_count = 2
ecs_worker_min_capacity  = 2
ecs_worker_max_capacity  = 4

ecs_autoscaling_cpu_target             = 70
ecs_deployment_minimum_healthy_percent = 100
ecs_deployment_maximum_percent         = 200
ecs_health_check_grace_period_seconds  = 120
ecs_enable_execute_command             = true
ecs_wait_for_steady_state              = false
ecs_container_insights                 = "enabled"
ecs_readonly_root_filesystem           = false
ecs_tmpfs_size_mib                     = 0
ecs_capacity_provider_strategy = [
  {
    capacity_provider = "FARGATE"
    weight            = 1
    base              = 0
  },
]
ecs_scale_in_cooldown_seconds  = 300
ecs_scale_out_cooldown_seconds = 60

worker_queue_command = [
  "php", "artisan", "queue:work", "redis",
  "--queue=default",
  "--sleep=3", "--tries=3", "--timeout=300",
]

# ---------------------------------------------------------------------------
# WAF — managed rules in count mode until tuned
# ---------------------------------------------------------------------------

waf_enabled               = true
waf_default_action        = "allow"
waf_rate_limit            = 2000
waf_rate_limit_count_only = true
waf_rate_limit_priority   = 50
waf_blocked_ip_addresses  = []
waf_allowed_ip_addresses  = []
waf_redacted_log_fields   = ["authorization", "cookie"]

# Stage 1 of docs/WAF.md: the low false-positive groups (known bad inputs, IP
# reputation) block; the Common and SQLi groups and the rate rule still count.
waf_managed_rule_groups = [
  {
    name           = "AWSManagedRulesCommonRuleSet"
    vendor_name    = "AWS"
    priority       = 10
    count_override = true
  },
  {
    name           = "AWSManagedRulesKnownBadInputsRuleSet"
    vendor_name    = "AWS"
    priority       = 20
    count_override = false
  },
  {
    name           = "AWSManagedRulesSQLiRuleSet"
    vendor_name    = "AWS"
    priority       = 30
    count_override = true
  },
  {
    name           = "AWSManagedRulesAmazonIpReputationList"
    vendor_name    = "AWS"
    priority       = 40
    count_override = false
  },
]

# ---------------------------------------------------------------------------
# Pipeline — off. Choose the production branch before enabling it.
# ---------------------------------------------------------------------------

pipeline_enabled = true

pipeline_source_connection_arn = "arn:aws:codeconnections:eu-central-1:520569937554:connection/40890cec-785c-4cc3-bde9-5929e5feaa76"
pipeline_source_repository_id  = "BabPlusCo/grac"
pipeline_source_branch         = "main"
pipeline_manual_approval       = true
pipeline_buildspec_path        = "buildspec.yml"

pipeline_build_compute_type    = "BUILD_GENERAL1_LARGE"
pipeline_build_image           = "aws/codebuild/amazonlinux2-x86_64-standard:5.0"
pipeline_build_timeout_minutes = 45

# ---------------------------------------------------------------------------
# Scheduler — runs `php artisan schedule:run` every minute; enable at go-live
# ---------------------------------------------------------------------------

scheduler_enabled = true

# ---------------------------------------------------------------------------
# Observability — MANUAL: create SNS topic then set ARN
# ---------------------------------------------------------------------------

alarm_sns_topic_arn = "arn:aws:sns:eu-central-1:520569937554:graspcore-prod-alerts"

# CloudFront alarm (5xx on the media distribution). CloudFront metrics exist only
# in us-east-1, so it uses its own SNS topic there, created by hand
# (docs/MANUAL-RESOURCES.md). Set to null to switch the alarm off.
cloudfront_alarm_sns_topic_arn = "arn:aws:sns:us-east-1:520569937554:graspcore-prod-alerts-edge"

# ---------------------------------------------------------------------------
# Laravel
# ---------------------------------------------------------------------------

app_name          = "GraspCore"
upload_max_size   = "110M" # media center: 20 images x 5 MB in one request
queue_retry_after = 360    # must exceed queue:work --timeout (300)
app_debug         = false
mail_mailer       = "ses"
mail_from_address = "no-reply@graspcore.com"
