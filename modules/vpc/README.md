# vpc

Three-tier VPC spanning a configurable number of availability zones.

```
                       Internet
                          |
                    [ internet gateway ]
                          |
  public   10.x.0.0/24    +-- ALB, NAT gateway        (route: 0.0.0.0/0 -> igw)
  app      10.x.10.0/24   +-- ECS tasks, endpoints    (route: 0.0.0.0/0 -> nat)
  data     10.x.20.0/24   +-- RDS, ElastiCache        (no default route)
```

| Tier | Internet route | Holds |
| --- | --- | --- |
| `public` | Internet gateway | ALB, NAT gateways |
| `app` | NAT gateway | ECS tasks, interface VPC endpoints |
| `data` | none | RDS, ElastiCache |

The data tier has no default route at all — not a NAT route. A compromised
database instance has no path off the network, and patching is the managed
service's problem, not ours.

## Design notes

**Subnet keys are availability zones, not indexes.** `for_each` is keyed by AZ
name, so raising `availability_zone_count` adds subnets without renumbering —
and therefore without destroying — the ones that already exist.

**NAT count is independent of AZ count.** `nat_gateway_count = 1` shares one
gateway across every AZ (roughly $32/month plus data processing, and a single
point of failure); setting it equal to `availability_zone_count` gives each AZ
its own, removing both the cross-AZ transfer charge and the shared failure
domain. Each app subnet gets its own route table so the two layouts differ
only in this variable.

**S3 gateway endpoint** is always created and attached to the app and data
route tables. It costs nothing and keeps S3 traffic — uploads, ECR image
layers, ALB access logs — off the NAT gateways, where it would otherwise be
billed per gigabyte.

**Interface endpoints are opt-in** through `interface_endpoint_services`. Each
one bills hourly per AZ, so dev typically runs none and reaches AWS APIs
through NAT, while production takes endpoints for `ecr.api`, `ecr.dkr`,
`logs`, `secretsmanager` and `ssmmessages` (the last is what ECS Exec needs).

**The default security group is stripped.** Declaring
`aws_default_security_group` with no rule blocks removes everything AWS
creates, satisfying CIS AWS Foundations 5.4.

## Flow logs

Always enabled. `flow_log_destination_type` selects CloudWatch Logs (log group
encrypted with `flow_log_kms_key_arn`, retention from
`flow_log_retention_in_days`) or S3 (cheaper for long retention; requires
`flow_log_s3_bucket_arn`). The CloudWatch path also creates a scoped IAM role
whose write permissions are confined to the one log group.

## Usage

```hcl
module "vpc" {
  source = "../../modules/vpc"

  client_name = var.client_name
  environment = var.environment

  vpc_cidr                = var.vpc_cidr
  availability_zone_count = var.availability_zone_count
  public_subnet_cidrs     = var.public_subnet_cidrs
  app_subnet_cidrs        = var.app_subnet_cidrs
  data_subnet_cidrs       = var.data_subnet_cidrs
  nat_gateway_count       = var.nat_gateway_count

  flow_log_destination_type  = var.flow_log_destination_type
  flow_log_traffic_type      = var.flow_log_traffic_type
  flow_log_retention_in_days = var.log_retention_in_days
  flow_log_kms_key_arn       = module.kms.key_arns["logs"]

  interface_endpoint_services = var.interface_endpoint_services
}
```

## Inputs

| Name | Type | Required | Description |
| --- | --- | --- | --- |
| `client_name` | `string` | yes | Client identifier, lowercase. |
| `environment` | `string` | yes | Environment identifier, lowercase. |
| `vpc_cidr` | `string` | yes | IPv4 CIDR block for the VPC. |
| `availability_zone_count` | `number` | yes | AZs to span (2-6). |
| `public_subnet_cidrs` | `list(string)` | yes | One CIDR per AZ. |
| `app_subnet_cidrs` | `list(string)` | yes | One CIDR per AZ. |
| `data_subnet_cidrs` | `list(string)` | yes | One CIDR per AZ. |
| `nat_gateway_count` | `number` | yes | 1, or equal to the AZ count for per-AZ redundancy. |
| `flow_log_destination_type` | `string` | yes | `cloud-watch-logs` or `s3`. |
| `flow_log_traffic_type` | `string` | yes | `ALL`, `ACCEPT` or `REJECT`. |
| `flow_log_retention_in_days` | `number` | yes | CloudWatch retention. |
| `flow_log_kms_key_arn` | `string` | yes | Key encrypting the flow log group. |
| `flow_log_s3_bucket_arn` | `string` | no | Required only when the destination is `s3`. |
| `interface_endpoint_services` | `list(string)` | yes | Service short names, e.g. `["ecr.api", "logs"]`. Empty list creates none. |

The three subnet CIDR lists must each hold exactly `availability_zone_count`
entries; a precondition on the VPC fails the plan otherwise, rather than
letting a short list produce a half-built network.

## Outputs

`vpc_id`, `vpc_arn`, `vpc_cidr_block`, `availability_zones`,
`public_subnet_ids`, `app_subnet_ids`, `data_subnet_ids`, the matching CIDR
lists, `internet_gateway_id`, `nat_gateway_ids`, `nat_public_ips`, the route
table IDs, `s3_gateway_endpoint_id`, `interface_endpoint_ids`,
`vpc_endpoint_security_group_id`, `default_security_group_id`,
`flow_log_group_name`.

`nat_public_ips` is the set of addresses this environment egresses from — the
list to hand to a third party that allowlists by IP.
