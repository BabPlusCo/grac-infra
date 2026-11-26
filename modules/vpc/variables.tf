variable "client_name" {
  description = "Client identifier used in every resource name, lowercase (e.g. \"graspcore\")."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name, lowercase (e.g. \"dev\", \"prod\")."
  type        = string
}

variable "vpc_cidr" {
  description = "IPv4 CIDR block for the VPC."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.vpc_cidr))
    error_message = "vpc_cidr must be a valid IPv4 CIDR block."
  }
}

variable "availability_zone_count" {
  description = "Number of availability zones to span. Must equal the length of each subnet CIDR list."
  type        = number

  validation {
    condition     = var.availability_zone_count >= 2 && var.availability_zone_count <= 6
    error_message = "availability_zone_count must be between 2 and 6; RDS subnet groups and ALB both require at least two."
  }
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for the public tier (ALB, NAT gateways), one per availability zone."
  type        = list(string)

  validation {
    condition     = alltrue([for cidr in var.public_subnet_cidrs : can(cidrnetmask(cidr))])
    error_message = "Every entry in public_subnet_cidrs must be a valid IPv4 CIDR block."
  }
}

variable "app_subnet_cidrs" {
  description = "CIDR blocks for the private application tier (ECS tasks, VPC interface endpoints), one per availability zone."
  type        = list(string)

  validation {
    condition     = alltrue([for cidr in var.app_subnet_cidrs : can(cidrnetmask(cidr))])
    error_message = "Every entry in app_subnet_cidrs must be a valid IPv4 CIDR block."
  }
}

variable "data_subnet_cidrs" {
  description = "CIDR blocks for the isolated data tier (RDS, ElastiCache), one per availability zone. This tier has no route to the internet."
  type        = list(string)

  validation {
    condition     = alltrue([for cidr in var.data_subnet_cidrs : can(cidrnetmask(cidr))])
    error_message = "Every entry in data_subnet_cidrs must be a valid IPv4 CIDR block."
  }
}

variable "nat_gateway_count" {
  description = "Number of NAT gateways. 1 is a single point of failure and the cheap choice for non-production; set it equal to availability_zone_count for per-AZ redundancy."
  type        = number

  validation {
    condition     = var.nat_gateway_count >= 1
    error_message = "nat_gateway_count must be at least 1; the application tier needs egress for image pulls and outbound API calls."
  }
}

variable "flow_log_destination_type" {
  description = "Where VPC flow logs are delivered: \"cloud-watch-logs\" or \"s3\"."
  type        = string

  validation {
    condition     = contains(["cloud-watch-logs", "s3"], var.flow_log_destination_type)
    error_message = "flow_log_destination_type must be \"cloud-watch-logs\" or \"s3\"."
  }
}

variable "flow_log_traffic_type" {
  description = "Traffic captured by flow logs: \"ALL\", \"ACCEPT\" or \"REJECT\"."
  type        = string

  validation {
    condition     = contains(["ALL", "ACCEPT", "REJECT"], var.flow_log_traffic_type)
    error_message = "flow_log_traffic_type must be ALL, ACCEPT or REJECT."
  }
}

variable "flow_log_retention_in_days" {
  description = "Retention of the flow log CloudWatch log group, in days. Ignored when flow logs go to S3."
  type        = number

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.flow_log_retention_in_days)
    error_message = "flow_log_retention_in_days must be one of the retention periods CloudWatch Logs accepts."
  }
}

variable "flow_log_kms_key_arn" {
  description = "KMS key ARN encrypting the flow log CloudWatch log group. Ignored when flow logs go to S3."
  type        = string
}

variable "flow_log_s3_bucket_arn" {
  description = "S3 bucket ARN receiving flow logs. Required when flow_log_destination_type is \"s3\", otherwise null."
  type        = string
  default     = null
}

variable "interface_endpoint_services" {
  description = "Service short names to create interface VPC endpoints for, e.g. [\"ecr.api\", \"ecr.dkr\", \"logs\", \"secretsmanager\"]. Empty list creates none; each endpoint carries an hourly charge per AZ."
  type        = list(string)
}

variable "interface_endpoint_az_count" {
  description = "Number of AZs to spread interface VPC endpoints across. Defaults to availability_zone_count when null. Fewer AZs reduces endpoint hourly cost."
  type        = number
  default     = null

  validation {
    condition     = var.interface_endpoint_az_count == null || var.interface_endpoint_az_count >= 1
    error_message = "interface_endpoint_az_count must be at least 1 when set."
  }
}
