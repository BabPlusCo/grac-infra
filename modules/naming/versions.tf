# NOTE ON THE BLOCK NAME
# "terraform" here is the name of the HCL settings block in the language
# itself, not a reference to the Terraform CLI. OpenTofu kept the block name
# for compatibility; `tofu {}` is rejected with "Blocks of type \"tofu\" are
# not expected here". This repository is driven exclusively by the `tofu`
# binary - see README.md.

terraform {
  required_version = ">= 1.8.0"
}
