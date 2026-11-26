variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

variable "vpc_id" {
  description = "ID of the VPC the load balancer and target group live in."
  type        = string
}

variable "subnet_ids" {
  description = "Public subnet IDs the load balancer is attached to, at least two."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "An ALB requires subnets in at least two availability zones."
  }
}

variable "internal" {
  description = "Place the load balancer on private addresses only. False puts it on the internet, which is what CloudFront needs as an origin."
  type        = bool
}

variable "https_ingress_cidr_blocks" {
  description = "CIDR blocks allowed to reach the HTTPS listener. Open to the internet only where CloudFront is not the sole client; otherwise restrict to the CloudFront managed prefix list via cloudfront_prefix_list_id."
  type        = list(string)
}

variable "http_ingress_cidr_blocks" {
  description = "CIDR blocks allowed to reach the HTTP listener. That listener only ever returns a 301 to HTTPS, so opening it costs nothing but is still explicit."
  type        = list(string)
}

variable "cloudfront_prefix_list_id" {
  description = "AWS-managed prefix list ID for CloudFront origin-facing addresses (com.amazonaws.global.cloudfront.origin-facing). Set it to admit only CloudFront, so the ALB's own DNS name cannot be used to bypass the WAF and the CDN. The rule opens whichever port the listener actually serves - 443 with a certificate, 80 without. Null skips the rule."
  type        = string
  default     = null
}

variable "target_port" {
  description = "Port the container listens on. Targets are registered by IP because Fargate tasks have no instance to register."
  type        = number
}

variable "target_protocol" {
  description = "Protocol used to reach the targets, e.g. \"HTTP\"."
  type        = string
}

variable "egress_cidr_blocks" {
  description = "CIDR blocks the load balancer may open connections to - the application subnets. Restricting egress keeps a compromised listener from reaching the rest of the VPC."
  type        = list(string)
}

# ---------------------------------------------------------------------------
# TLS
# ---------------------------------------------------------------------------

variable "certificate_arn" {
  description = <<-EOT
    ACM certificate ARN for the HTTPS listener, in the same region as the load
    balancer.

    Null creates no HTTPS listener at all: the HTTP listener forwards to the
    target group instead of redirecting. That is only defensible behind
    CloudFront with cloudfront_prefix_list_id set and no CIDR ingress, which
    is the arrangement for an environment that has no domain yet - an ALB
    cannot use a default certificate the way CloudFront can, because ACM has
    nothing to validate without a domain.
  EOT

  type    = string
  default = null
}

variable "additional_certificate_arns" {
  description = "Further ACM certificate ARNs to attach to the HTTPS listener, for additional hostnames."
  type        = list(string)
  default     = []
}

variable "ssl_policy" {
  description = "ELB security policy for the HTTPS listener, e.g. \"ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09\". Ignored when certificate_arn is null."
  type        = string
  default     = null
}

variable "allowed_host_headers" {
  description = "Host header values forwarded to the target group. When non-empty, the HTTPS default action returns 403 and only matching Host headers are served; HTTP redirects to HTTPS only for matching hosts. Use the public app hostname (e.g. dev.example.com) to block direct access via the ALB DNS name."
  type        = list(string)
  default     = []
}

variable "app_root_redirect" {
  description = "When set, HTTPS requests to source_host_header with path / redirect to destination_hostname (paths with a segment forward to the target group)."
  type = object({
    source_host_header   = string
    destination_hostname = string
    status_code          = optional(string, "HTTP_302")
  })
  default = null
}

# ---------------------------------------------------------------------------
# Behaviour
# ---------------------------------------------------------------------------

variable "idle_timeout" {
  description = "Seconds a connection may stay idle before the load balancer closes it. Raise it above any long-poll or streaming response the application produces."
  type        = number

  validation {
    condition     = var.idle_timeout >= 1 && var.idle_timeout <= 4000
    error_message = "idle_timeout must be between 1 and 4000 seconds."
  }
}

variable "deregistration_delay" {
  description = "Seconds the load balancer keeps draining a target after deregistration. Must exceed the longest request the application serves, or deploys will cut requests off mid-flight."
  type        = number

  validation {
    condition     = var.deregistration_delay >= 0 && var.deregistration_delay <= 3600
    error_message = "deregistration_delay must be between 0 and 3600 seconds."
  }
}

variable "enable_deletion_protection" {
  description = "Refuse to delete the load balancer through the API until this is turned off."
  type        = bool
}

variable "enable_http2" {
  description = "Serve HTTP/2 to clients."
  type        = bool
  default     = true
}

variable "stickiness" {
  description = "Session affinity by load balancer cookie. Null disables it, which is correct for an application holding session state in Redis rather than in memory."
  type = object({
    cookie_duration_seconds = number
  })
  default = null
}

# ---------------------------------------------------------------------------
# Health check
# ---------------------------------------------------------------------------

variable "health_check" {
  description = "Target group health check. The path must be served by the application without authentication and must not itself depend on the database, or a database blip becomes a full outage."
  type = object({
    path                = string
    matcher             = string
    interval_seconds    = number
    timeout_seconds     = number
    healthy_threshold   = number
    unhealthy_threshold = number
  })

  validation {
    condition     = var.health_check.timeout_seconds < var.health_check.interval_seconds
    error_message = "health_check.timeout_seconds must be less than interval_seconds."
  }
}

# ---------------------------------------------------------------------------
# Logging and WAF
# ---------------------------------------------------------------------------

variable "access_logs_bucket" {
  description = "Name of the S3 bucket receiving access logs. The bucket policy must already admit the ELB log delivery principal - the s3 module's alb_log_delivery flag does this."
  type        = string
}

variable "access_logs_prefix" {
  description = "Key prefix for access logs within the bucket."
  type        = string
}

variable "associate_web_acl" {
  description = "Associate a REGIONAL WAF web ACL with the load balancer. A plain boolean, deliberately separate from web_acl_arn: that ARN is usually a not-yet-created web ACL's computed attribute in the same apply, which OpenTofu cannot resolve at plan time when used to gate a count. This variable is what the count is gated on instead."
  type        = bool
}

variable "web_acl_arn" {
  description = "ARN of the REGIONAL WAF web ACL to associate. Required when associate_web_acl is true; ignored otherwise. Safe to be unknown until apply - it is only ever used as an argument value, never to decide how many resources exist."
  type        = string
  default     = null
}
