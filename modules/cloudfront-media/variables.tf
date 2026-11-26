variable "client_name" {
  description = "Client identifier used in every resource name."
  type        = string
}

variable "environment" {
  description = "Environment identifier used in every resource name."
  type        = string
}

variable "origin_domain_name" {
  description = "Regional domain name of the private S3 bucket."
  type        = string
}

variable "price_class" {
  description = "Edge locations used. PriceClass_100 is Europe and North America only; PriceClass_200 adds the Middle East and Asia."
  type        = string
  default     = "PriceClass_200"

  validation {
    condition     = contains(["PriceClass_100", "PriceClass_200", "PriceClass_All"], var.price_class)
    error_message = "price_class must be PriceClass_100, PriceClass_200 or PriceClass_All."
  }
}

variable "aliases" {
  description = "Custom hostnames for the distribution. Needs acm_certificate_arn."
  type        = list(string)
  default     = []
}

variable "acm_certificate_arn" {
  description = "ACM certificate in us-east-1 for the aliases. Null uses the default *.cloudfront.net certificate."
  type        = string
  default     = null
}
