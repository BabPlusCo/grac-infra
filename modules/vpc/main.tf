# ---------------------------------------------------------------------------
# vpc
#
# Three-tier VPC across a configurable number of availability zones:
#
#   public  - internet-facing: ALB and NAT gateways.
#   app     - private with egress via NAT: ECS tasks, interface endpoints.
#   data    - isolated, no route to the internet: RDS, ElastiCache.
#
# NAT gateway count is independent of the AZ count so non-production can run a
# single NAT and production one per AZ.
# ---------------------------------------------------------------------------

data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

module "naming" {
  source      = "../naming"
  client_name = var.client_name
  environment = var.environment

  resource_types = [
    "vpc",
    "igw",
    "nat",
    "eip-nat",
    "subnet-public",
    "subnet-app",
    "subnet-data",
    "rt-public",
    "rt-app",
    "rt-data",
    "vpce-s3",
    "vpce",
    "vpce-sg",
    "sg-default",
    "log-vpc-flow",
    "role-vpc-flow",
  ]
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, var.availability_zone_count)

  # Subnet maps are keyed by availability zone so that adding an AZ later never
  # renumbers - and therefore never destroys - the existing subnets.
  public_subnets = {
    for index, az in local.azs : az => {
      cidr_block = var.public_subnet_cidrs[index]
      index      = index
    }
  }

  app_subnets = {
    for index, az in local.azs : az => {
      cidr_block = var.app_subnet_cidrs[index]
      index      = index
    }
  }

  data_subnets = {
    for index, az in local.azs : az => {
      cidr_block = var.data_subnet_cidrs[index]
      index      = index
    }
  }

  # NAT gateways live in the first N public subnets.
  nat_azs = slice(local.azs, 0, min(var.nat_gateway_count, var.availability_zone_count))

  # Each app subnet routes through the NAT in its own AZ when one exists,
  # otherwise it falls back to the first NAT. With nat_gateway_count = 1 every
  # AZ shares one gateway; with one per AZ, cross-AZ data transfer is avoided
  # and the loss of an AZ does not take egress with it.
  app_subnet_nat_az = {
    for index, az in local.azs : az => local.nat_azs[index % length(local.nat_azs)]
  }

  create_cloudwatch_flow_logs = var.flow_log_destination_type == "cloud-watch-logs"

  # Availability zones are returned as e.g. "eu-central-1a"; the trailing
  # letter is the per-AZ discriminator appended to resource names.
  az_suffix = { for az in local.azs : az => substr(az, -1, 1) }

  interface_endpoint_az_count = coalesce(var.interface_endpoint_az_count, var.availability_zone_count)

  interface_endpoint_subnet_ids = [
    for az in slice(local.azs, 0, min(local.interface_endpoint_az_count, var.availability_zone_count)) :
    aws_subnet.app[az].id
  ]
}

# ---------------------------------------------------------------------------
# VPC
# ---------------------------------------------------------------------------

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = module.naming.names["vpc"]
  }

  lifecycle {
    precondition {
      condition = alltrue([
        length(var.public_subnet_cidrs) == var.availability_zone_count,
        length(var.app_subnet_cidrs) == var.availability_zone_count,
        length(var.data_subnet_cidrs) == var.availability_zone_count,
      ])
      error_message = "public_subnet_cidrs, app_subnet_cidrs and data_subnet_cidrs must each contain exactly availability_zone_count entries."
    }

    precondition {
      condition     = var.availability_zone_count <= length(data.aws_availability_zones.available.names)
      error_message = "availability_zone_count exceeds the number of availability zones in this region."
    }

    precondition {
      condition     = var.flow_log_destination_type != "s3" || var.flow_log_s3_bucket_arn != null
      error_message = "flow_log_s3_bucket_arn is required when flow_log_destination_type is \"s3\"."
    }
  }
}

# CIS AWS Foundations 5.4: the default security group must allow no traffic.
# Declaring it with no ingress or egress blocks strips every rule AWS creates.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = module.naming.names["sg-default"]
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = module.naming.names["igw"]
  }
}

# ---------------------------------------------------------------------------
# Subnets
# ---------------------------------------------------------------------------

resource "aws_subnet" "public" {
  for_each = local.public_subnets

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = each.value.cidr_block

  # Nothing in this tier is addressed directly: the ALB brings its own public
  # addresses and NAT gateways use an allocated EIP.
  map_public_ip_on_launch = false

  tags = {
    Name = "${module.naming.names["subnet-public"]}-${local.az_suffix[each.key]}"
    Tier = "public"
  }
}

resource "aws_subnet" "app" {
  for_each = local.app_subnets

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = each.value.cidr_block

  tags = {
    Name = "${module.naming.names["subnet-app"]}-${local.az_suffix[each.key]}"
    Tier = "app"
  }
}

resource "aws_subnet" "data" {
  for_each = local.data_subnets

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = each.value.cidr_block

  tags = {
    Name = "${module.naming.names["subnet-data"]}-${local.az_suffix[each.key]}"
    Tier = "data"
  }
}

# ---------------------------------------------------------------------------
# NAT gateways
# ---------------------------------------------------------------------------

resource "aws_eip" "nat" {
  for_each = toset(local.nat_azs)

  domain = "vpc"

  tags = {
    Name = "${module.naming.names["eip-nat"]}-${local.az_suffix[each.key]}"
  }

  depends_on = [aws_internet_gateway.this]

  timeouts {
    delete = "15m"
  }
}

resource "aws_nat_gateway" "this" {
  for_each = toset(local.nat_azs)

  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.public[each.key].id

  tags = {
    Name = "${module.naming.names["nat"]}-${local.az_suffix[each.key]}"
  }

  depends_on = [aws_internet_gateway.this]

  timeouts {
    create = "10m"
    delete = "15m"
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ---------------------------------------------------------------------------
# Route tables
# ---------------------------------------------------------------------------

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = module.naming.names["rt-public"]
  }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# One route table per AZ so each app subnet can point at a different NAT.
resource "aws_route_table" "app" {
  for_each = local.app_subnets

  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${module.naming.names["rt-app"]}-${local.az_suffix[each.key]}"
  }
}

resource "aws_route" "app_nat" {
  for_each = local.app_subnets

  route_table_id         = aws_route_table.app[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[local.app_subnet_nat_az[each.key]].id
}

resource "aws_route_table_association" "app" {
  for_each = aws_subnet.app

  subnet_id      = each.value.id
  route_table_id = aws_route_table.app[each.key].id
}

# The data tier is deliberately isolated: local routes and the S3 gateway
# endpoint only. Patching happens through the app tier, not from the database.
resource "aws_route_table" "data" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = module.naming.names["rt-data"]
  }
}

resource "aws_route_table_association" "data" {
  for_each = aws_subnet.data

  subnet_id      = each.value.id
  route_table_id = aws_route_table.data.id
}

# ---------------------------------------------------------------------------
# VPC endpoints
# ---------------------------------------------------------------------------

# Gateway endpoint: no hourly charge, and it keeps S3 traffic (uploads, ECR
# image layers, ALB access logs) off the NAT gateways entirely.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${data.aws_region.current.region}.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = concat(
    [for rt in aws_route_table.app : rt.id],
    [aws_route_table.data.id],
  )

  tags = {
    Name = module.naming.names["vpce-s3"]
  }
}

resource "aws_security_group" "vpc_endpoints" {
  count = length(var.interface_endpoint_services) > 0 ? 1 : 0

  name        = module.naming.names["vpce-sg"]
  description = "HTTPS from inside the VPC to interface VPC endpoints"
  vpc_id      = aws_vpc.this.id

  tags = {
    Name = module.naming.names["vpce-sg"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "vpc_endpoints_https" {
  count = length(var.interface_endpoint_services) > 0 ? 1 : 0

  security_group_id = aws_security_group.vpc_endpoints[0].id
  description       = "HTTPS from within the VPC"
  cidr_ipv4         = aws_vpc.this.cidr_block
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "vpc_endpoints_https" {
  count = length(var.interface_endpoint_services) > 0 ? 1 : 0

  security_group_id = aws_security_group.vpc_endpoints[0].id
  description       = "HTTPS responses to the VPC"
  cidr_ipv4         = aws_vpc.this.cidr_block
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

resource "aws_vpc_endpoint" "interface" {
  for_each = toset(var.interface_endpoint_services)

  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${data.aws_region.current.region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = local.interface_endpoint_subnet_ids
  security_group_ids  = [aws_security_group.vpc_endpoints[0].id]
  private_dns_enabled = true

  tags = {
    Name = "${module.naming.names["vpce"]}-${replace(each.key, ".", "-")}"
  }

  lifecycle {
    precondition {
      condition     = local.interface_endpoint_az_count <= var.availability_zone_count
      error_message = "interface_endpoint_az_count cannot exceed availability_zone_count."
    }
  }
}

# ---------------------------------------------------------------------------
# Flow logs
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "flow_log" {
  count = local.create_cloudwatch_flow_logs ? 1 : 0

  name              = module.naming.names["log-vpc-flow"]
  retention_in_days = var.flow_log_retention_in_days
  kms_key_id        = var.flow_log_kms_key_arn
}

data "aws_iam_policy_document" "flow_log_assume_role" {
  count = local.create_cloudwatch_flow_logs ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

data "aws_iam_policy_document" "flow_log" {
  count = local.create_cloudwatch_flow_logs ? 1 : 0

  statement {
    sid    = "WriteFlowLogsToLogGroup"
    effect = "Allow"

    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogStreams",
    ]

    resources = [
      aws_cloudwatch_log_group.flow_log[0].arn,
      "${aws_cloudwatch_log_group.flow_log[0].arn}:*",
    ]
  }

  # DescribeLogGroups is evaluated before the group is known, so it cannot be
  # scoped to a single group; it is confined to this account and region.
  statement {
    sid       = "DescribeLogGroupsInThisAccount"
    effect    = "Allow"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["arn:${data.aws_partition.current.partition}:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:*"]
  }
}

resource "aws_iam_role" "flow_log" {
  count = local.create_cloudwatch_flow_logs ? 1 : 0

  name               = module.naming.names["role-vpc-flow"]
  assume_role_policy = data.aws_iam_policy_document.flow_log_assume_role[0].json
}

resource "aws_iam_role_policy" "flow_log" {
  count = local.create_cloudwatch_flow_logs ? 1 : 0

  name   = module.naming.names["role-vpc-flow"]
  role   = aws_iam_role.flow_log[0].id
  policy = data.aws_iam_policy_document.flow_log[0].json
}

resource "aws_flow_log" "this" {
  vpc_id       = aws_vpc.this.id
  traffic_type = var.flow_log_traffic_type

  log_destination_type = var.flow_log_destination_type
  log_destination      = local.create_cloudwatch_flow_logs ? aws_cloudwatch_log_group.flow_log[0].arn : var.flow_log_s3_bucket_arn
  iam_role_arn         = local.create_cloudwatch_flow_logs ? aws_iam_role.flow_log[0].arn : null

  tags = {
    Name = module.naming.names["log-vpc-flow"]
  }
}
