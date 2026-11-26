# naming

Single implementation of the repository naming convention.

```
{resource}-{client_name}-{environment}
```

| Example call | Result |
| --- | --- |
| `resource_types = ["rds"]`, client `graspcore`, env `prod` | `rds-graspcore-prod` |
| `resource_types = ["alb"]`, client `graspcore`, env `dev` | `alb-graspcore-dev` |
| `resource_types = ["subnet-app"]`, client `graspcore`, env `dev` | `subnet-app-graspcore-dev` |

Everything is lowercased and validated against `^[a-z0-9]([a-z0-9-]*[a-z0-9])?$`,
because S3 bucket names, RDS identifiers, ElastiCache identifiers and several
other services reject uppercase.

## Usage

Every module calls this module once, listing the resource types it creates:

```hcl
module "naming" {
  source         = "../naming"
  client_name    = var.client_name
  environment    = var.environment
  resource_types = ["vpc", "igw", "nat", "subnet-public"]
}

resource "aws_vpc" "this" {
  cidr_block = var.vpc_cidr
  tags       = { Name = module.naming.names["vpc"] }
}
```

Resources that exist more than once per environment (subnets, NAT gateways,
route tables) append a discriminator to the generated name — the availability
zone letter or an index — producing e.g. `subnet-app-graspcore-prod-a`.

This module creates no resources, declares no providers and needs no
credentials; it is pure string computation and is safe to call from any module.

## Inputs

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `client_name` | `string` | yes | Client identifier, lowercase. |
| `environment` | `string` | yes | Environment identifier, lowercase. |
| `resource_types` | `list(string)` | yes | Resource type prefixes to generate names for. |

## Outputs

| Name | Description |
| --- | --- |
| `prefix` | `{client_name}-{environment}`, e.g. `graspcore-prod`. |
| `names` | Map of resource type to full name. |
| `names_short` | Same map truncated to 32 characters. |
