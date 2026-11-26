# ---------------------------------------------------------------------------
# naming
#
# The single implementation of the repository naming convention:
#
#     {resource}-{client_name}-{environment}      e.g. rds-graspcore-prod
#
# Every module calls this module instead of building names inline, so the
# convention exists in exactly one place. The module creates no resources and
# needs no provider or credentials.
# ---------------------------------------------------------------------------

locals {
  # "graspcore-prod" - the invariant tail of every name in an environment.
  name_prefix = lower("${var.client_name}-${var.environment}")

  # resource type -> fully qualified name, e.g. "rds" => "rds-graspcore-prod".
  names = {
    for resource_type in var.resource_types :
    resource_type => lower("${resource_type}-${local.name_prefix}")
  }

  # Names truncated to 32 characters, for services with short identifier
  # limits (ALB target groups, ELB names, IAM role paths in some contexts).
  names_short = {
    for resource_type, name in local.names :
    resource_type => substr(name, 0, 32)
  }
}
