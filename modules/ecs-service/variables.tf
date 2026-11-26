variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

variable "service_key" {
  description = "Short service name suffix for resource naming (web, api, mailhog)."
  type        = string
}

variable "cluster_id" {
  description = "ID of the shared ECS cluster."
  type        = string
}

variable "cluster_name" {
  description = "Name of the shared ECS cluster (for autoscaling resource_id)."
  type        = string
}

variable "exec_log_group_arn" {
  description = "ARN of the shared ECS Exec log group on the cluster."
  type        = string
  default     = null
}

# ---------------------------------------------------------------------------
# Placement
# ---------------------------------------------------------------------------

variable "vpc_id" {
  description = "ID of the VPC the service and its security group live in."
  type        = string
}

variable "subnet_ids" {
  description = "Subnet IDs the tasks run in. Use the private application tier; tasks are reached through the load balancer, not directly."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "Run tasks across at least two availability zones."
  }
}

variable "alb_security_group_id" {
  description = "Security group ID of the load balancer. Required when register_with_alb is true."
  type        = string
  default     = null
}

variable "register_with_alb" {
  description = "Create ALB ingress rule and attach the service to target_group_arn. Use this bool instead of inferring from ARN presence so count/for_each stay plan-time known."
  type        = bool
  default     = false
}

variable "target_group_arn" {
  description = "ARN of the target group the service registers into. Required when register_with_alb is true."
  type        = string
  default     = null
}

variable "ingress_security_group_rules" {
  description = "Additional ingress rules from other security groups."
  type = list(object({
    description       = string
    security_group_id = string
    port              = number
  }))
  default = []
}

variable "additional_egress_cidr_rules" {
  description = "Egress to CIDR blocks (database tier, etc.)."
  type = list(object({
    description = string
    cidr_ipv4   = string
    port        = number
  }))
  default = []
}

variable "additional_egress_security_group_rules" {
  description = "Egress to other security groups by reference."
  type = list(object({
    description       = string
    security_group_id = string
    port              = number
  }))
  default = []
}

variable "service_registry_arn" {
  description = "Cloud Map service registry ARN for private DNS discovery. Required when enable_service_discovery is true."
  type        = string
  default     = null
}

variable "enable_service_discovery" {
  description = "Register the service with Cloud Map. Use this bool instead of inferring from ARN presence so for_each stays plan-time known."
  type        = bool
  default     = false
}

variable "enable_autoscaling" {
  description = "Create Application Auto Scaling target and policies."
  type        = bool
  default     = false
}

variable "https_egress_cidr_blocks" {
  description = "Destinations the tasks may reach over HTTPS: image pulls, AWS APIs and any third-party service the application calls. Usually [\"0.0.0.0/0\"]; narrow it to the VPC CIDR only if every AWS API in use is reachable through an interface endpoint and the application calls nothing on the internet."
  type        = list(string)
}


# ---------------------------------------------------------------------------
# Task definition
# ---------------------------------------------------------------------------

variable "container_name" {
  description = "Name of the container in the task definition. The load balancer references it by this name."
  type        = string
}

variable "container_image" {
  description = "Fully qualified image reference, e.g. \"123456789012.dkr.ecr.eu-central-1.amazonaws.com/ecr-app-graspcore-prod:v1.4.2\". Pin a tag or digest; \"latest\" makes the running version unknowable."
  type        = string
}

variable "aws_profile" {
  description = "AWS CLI profile for resolve_container_image.sh (must match the OpenTofu provider profile on local applies)."
  type        = string
  default     = null
}

variable "container_port" {
  description = "Port the application listens on inside the container."
  type        = number
}

variable "additional_container_ports" {
  description = "Extra container ports to expose on the task (e.g. MailHog UI on 8025). Each port gets a matching hostPort in awsvpc mode."
  type        = list(number)
  default     = []
}

variable "task_cpu" {
  description = "CPU units for the task. 1024 units is one vCPU; Fargate accepts 256, 512, 1024, 2048, 4096, 8192 and 16384."
  type        = number

  validation {
    condition     = contains([256, 512, 1024, 2048, 4096, 8192, 16384], var.task_cpu)
    error_message = "task_cpu must be a Fargate-supported value: 256, 512, 1024, 2048, 4096, 8192 or 16384."
  }
}

variable "task_memory" {
  description = "Memory for the task in MiB. Fargate constrains the valid range to the chosen task_cpu."
  type        = number

  validation {
    condition     = var.task_memory >= 512 && var.task_memory % 512 == 0
    error_message = "task_memory must be at least 512 MiB and a multiple of 512."
  }
}

variable "cpu_architecture" {
  description = "Task CPU architecture: \"X86_64\" or \"ARM64\". ARM64 is materially cheaper per vCPU-hour, but the image must be built for it."
  type        = string

  validation {
    condition     = contains(["X86_64", "ARM64"], var.cpu_architecture)
    error_message = "cpu_architecture must be X86_64 or ARM64."
  }
}

variable "environment_variables" {
  description = "Plaintext environment variables. Never put a credential here - it is visible to anyone with DescribeTaskDefinition. Use `secrets` instead."
  type        = map(string)
}

variable "secrets" {
  description = "Environment variables resolved at task start from Secrets Manager or SSM Parameter Store, as a map of variable name to secret ARN. The value never appears in the task definition."
  type        = map(string)
}

variable "container_command" {
  description = "Override the image's CMD. Empty list uses the image default."
  type        = list(string)
  default     = []
}

variable "container_health_check" {
  description = "Container-level health check run by the ECS agent, independent of the load balancer's. Null disables it and leaves health entirely to the target group."
  type = object({
    command      = list(string)
    interval     = number
    timeout      = number
    retries      = number
    start_period = number
  })
  default = null
}

variable "readonly_root_filesystem" {
  description = "Mount the container root filesystem read-only. Correct unless the application writes outside a mounted volume; a Node process writing temp files needs a writable /tmp, which is what tmpfs_size is for."
  type        = bool
}

variable "tmpfs_size_mib" {
  description = "Size of a tmpfs mounted at /tmp in MiB, for a read-only root filesystem. Zero mounts none."
  type        = number
  default     = 0
}

# ---------------------------------------------------------------------------
# Service
# ---------------------------------------------------------------------------

variable "desired_count" {
  description = "Task count the service starts with. Autoscaling takes over afterwards, so this only matters at first apply."
  type        = number
}

variable "min_capacity" {
  description = "Lower bound for autoscaling."
  type        = number
}

variable "max_capacity" {
  description = "Upper bound for autoscaling. It is also the ceiling on cost, so set it deliberately."
  type        = number
}

variable "deployment_minimum_healthy_percent" {
  description = "Percentage of desired_count that must stay healthy during a deployment. 100 means no capacity is removed before replacements are healthy."
  type        = number
}

variable "deployment_maximum_percent" {
  description = "Percentage of desired_count the service may reach during a deployment. 200 allows a full parallel set of tasks."
  type        = number
}

variable "health_check_grace_period_seconds" {
  description = "Seconds the service ignores load balancer health checks after a task starts. Must exceed cold-start time, or the service kills tasks that were still booting."
  type        = number
}

variable "enable_execute_command" {
  description = "Allow `aws ecs execute-command` into running tasks. Every session is logged to CloudWatch and encrypted with the supplied key."
  type        = bool
}

variable "wait_for_steady_state" {
  description = "Block the apply until the service reports steady state. It turns a broken deployment into a failed apply instead of a green apply and a silently failing service - at the cost of a much slower first apply, since it waits for tasks to pass health checks."
  type        = bool
}

variable "capacity_provider_strategy" {
  description = "Weighting across FARGATE and FARGATE_SPOT. Spot is materially cheaper but tasks receive a two-minute termination notice, so keep a base of on-demand capacity for anything user-facing."
  type = list(object({
    capacity_provider = string
    weight            = number
    base              = optional(number, 0)
  }))

  validation {
    condition = alltrue([
      for strategy in var.capacity_provider_strategy :
      contains(["FARGATE", "FARGATE_SPOT"], strategy.capacity_provider)
    ])
    error_message = "capacity_provider must be FARGATE or FARGATE_SPOT."
  }
}

# ---------------------------------------------------------------------------
# Autoscaling
# ---------------------------------------------------------------------------

variable "autoscaling_cpu_target" {
  description = "Average CPU utilisation percentage the service scales to hold. Null disables CPU-based scaling."
  type        = number
  default     = null
}

variable "autoscaling_memory_target" {
  description = "Average memory utilisation percentage the service scales to hold. Null disables memory-based scaling."
  type        = number
  default     = null
}

variable "autoscaling_request_count_target" {
  description = "Requests per target the service scales to hold. Tracks demand more directly than CPU for an I/O-bound web process. Null disables it."
  type        = number
  default     = null
}

variable "alb_arn_suffix" {
  description = "ARN suffix of the load balancer, required to build the request-count metric. Null when autoscaling_request_count_target is null."
  type        = string
  default     = null
}

variable "target_group_arn_suffix" {
  description = "ARN suffix of the target group, required to build the request-count metric. Null when autoscaling_request_count_target is null."
  type        = string
  default     = null
}

variable "scale_in_cooldown_seconds" {
  description = "Seconds after a scale-in before another may start. Longer than scale-out: shedding capacity too eagerly causes flapping."
  type        = number
}

variable "scale_out_cooldown_seconds" {
  description = "Seconds after a scale-out before another may start."
  type        = number
}

# ---------------------------------------------------------------------------
# Observability and permissions
# ---------------------------------------------------------------------------

variable "kms_key_arn" {
  description = "Customer-managed KMS key ARN for the log groups and for the ECS Exec session channel."
  type        = string
}

variable "secrets_kms_key_arns" {
  description = "KMS key ARNs protecting the entries referenced in var.secrets. The execution role is the principal that decrypts them at task start, so it needs kms:Decrypt on each - these are usually different keys from kms_key_arn, which only covers the log groups and the ECS Exec channel."
  type        = list(string)
  default     = []
}

variable "log_retention_in_days" {
  description = "Retention for the application and ECS Exec log groups."
  type        = number
}

variable "ecr_repository_arns" {
  description = "ARNs of the repositories the execution role may pull from. Scoping this is what keeps the role from pulling any image in the account."
  type        = list(string)
}

variable "task_policy_statements" {
  description = "Additional permissions for the task role - what the application itself may do, such as reading and writing its uploads bucket. Keep each statement scoped to specific resources."
  type = list(object({
    sid       = string
    effect    = string
    actions   = list(string)
    resources = list(string)
  }))

  validation {
    condition = alltrue([
      for statement in var.task_policy_statements :
      !contains(statement.actions, "*") && !contains(statement.resources, "*")
    ])
    error_message = "task_policy_statements must not use \"*\" for actions or resources; name the operations and the resources explicitly."
  }
}

variable "pipeline_managed_deployment" {
  description = "When true, CodePipeline owns container image updates. OpenTofu still defines the initial task definition but ignores container_definitions changes after that."
  type        = bool
  default     = false
}
