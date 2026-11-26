terraform {
  required_version = ">= 1.8.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0.0, < 7.0.0"
    }
    external = {
      source  = "hashicorp/external"
      version = ">= 2.3.0"
    }
    # terraform_data is built into OpenTofu (terraform.io/builtin/terraform).
    # Do not declare hashicorp/terraform — it is deprecated on the OpenTofu registry.
  }
}
