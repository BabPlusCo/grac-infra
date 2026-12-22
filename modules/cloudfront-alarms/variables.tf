variable "client_name" {
  description = "Client identifier used in resource names."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in resource names."
  type        = string
}

variable "distribution_id" {
  description = "CloudFront distribution to watch."
  type        = string
}

variable "sns_topic_arn" {
  description = "SNS topic in us-east-1 (CloudFront metrics exist only there, and an alarm can only notify a topic in its own Region). Created outside OpenTofu, like the eu-central-1 alerts topic."
  type        = string
}

variable "error_rate_threshold" {
  description = "5xx error rate (percent of requests) that triggers the alarm."
  type        = number
  default     = 5
}

variable "min_requests" {
  description = "Minimum requests in the period before the rate counts, so a handful of requests cannot trigger a false alarm."
  type        = number
  default     = 20
}
