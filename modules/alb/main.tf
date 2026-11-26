# ---------------------------------------------------------------------------
# alb
#
# Application Load Balancer fronting the ECS service, with an IP target group
# (Fargate tasks have no instance to register), an HTTP listener that does
# nothing but redirect to HTTPS, and an HTTPS listener carrying an ACM
# certificate.
# ---------------------------------------------------------------------------

module "naming" {
  source      = "../naming"
  client_name = var.client_name
  environment = var.environment

  resource_types = [
    "alb",
    "tg",
    "alb-sg",
  ]
}

locals {
  # An ALB cannot serve TLS without a certificate, and ACM cannot issue one
  # without a domain to validate. With no certificate the listener serves the
  # application directly on port 80 rather than redirecting to a listener that
  # does not exist.
  enable_https = var.certificate_arn != null

  # The port the outside world actually connects to.
  listener_port = local.enable_https ? 443 : 80

  restrict_hosts = local.enable_https && length(var.allowed_host_headers) > 0
}

resource "aws_security_group" "this" {
  name        = module.naming.names["alb-sg"]
  description = "Client traffic to ${module.naming.names["alb"]}"
  vpc_id      = var.vpc_id

  tags = {
    Name = module.naming.names["alb-sg"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  for_each = local.enable_https ? toset(var.https_ingress_cidr_blocks) : toset([])

  security_group_id = aws_security_group.this.id
  description       = "HTTPS from ${each.value}"
  cidr_ipv4         = each.value
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

# With a certificate, port 80 exists only to answer with a 301 and no request
# is ever served over it. Without one, this is the port the application is
# served on - which is why it must not be opened to a CIDR range in that case.
resource "aws_vpc_security_group_ingress_rule" "http" {
  for_each = toset(var.http_ingress_cidr_blocks)

  security_group_id = aws_security_group.this.id
  description       = local.enable_https ? "HTTP redirect to HTTPS from ${each.value}" : "HTTP from ${each.value}"
  cidr_ipv4         = each.value
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

# Admitting the CloudFront managed prefix list - and nothing else - is what
# stops a client reaching the ALB's own DNS name directly and bypassing both
# the CDN and the edge web ACL.
resource "aws_vpc_security_group_ingress_rule" "cloudfront" {
  count = var.cloudfront_prefix_list_id != null ? 1 : 0

  security_group_id = aws_security_group.this.id
  description       = "Origin traffic from CloudFront origin-facing addresses"
  prefix_list_id    = var.cloudfront_prefix_list_id
  from_port         = local.listener_port
  to_port           = local.listener_port
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "targets" {
  for_each = toset(var.egress_cidr_blocks)

  security_group_id = aws_security_group.this.id
  description       = "Application traffic to targets in ${each.value}"
  cidr_ipv4         = each.value
  from_port         = var.target_port
  to_port           = var.target_port
  ip_protocol       = "tcp"
}

resource "aws_lb" "this" {
  name               = module.naming.names_short["alb"]
  load_balancer_type = "application"
  internal           = var.internal
  subnets            = var.subnet_ids
  security_groups    = [aws_security_group.this.id]

  idle_timeout               = var.idle_timeout
  enable_http2               = var.enable_http2
  enable_deletion_protection = var.enable_deletion_protection

  # AWS FSBP ELB.4: headers that are not valid HTTP are dropped rather than
  # forwarded, which is what closes request-smuggling paths through the ALB.
  drop_invalid_header_fields = true
  desync_mitigation_mode     = "defensive"

  # AWS FSBP ELB.5.
  access_logs {
    enabled = true
    bucket  = var.access_logs_bucket
    prefix  = var.access_logs_prefix
  }

  tags = {
    Name = module.naming.names["alb"]
  }
}

resource "aws_lb_target_group" "this" {
  name        = module.naming.names_short["tg"]
  vpc_id      = var.vpc_id
  port        = var.target_port
  protocol    = var.target_protocol
  target_type = "ip"

  deregistration_delay = var.deregistration_delay

  health_check {
    enabled             = true
    path                = var.health_check.path
    matcher             = var.health_check.matcher
    interval            = var.health_check.interval_seconds
    timeout             = var.health_check.timeout_seconds
    healthy_threshold   = var.health_check.healthy_threshold
    unhealthy_threshold = var.health_check.unhealthy_threshold
    protocol            = var.target_protocol
  }

  dynamic "stickiness" {
    for_each = var.stickiness != null ? [var.stickiness] : []

    content {
      type            = "lb_cookie"
      cookie_duration = stickiness.value.cookie_duration_seconds
      enabled         = true
    }
  }

  tags = {
    Name = module.naming.names["tg"]
  }

  # The target group cannot be deleted while a listener forwards to it, so the
  # replacement has to exist before the old one goes.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  # Redirect when there is somewhere to redirect to; otherwise serve.
  dynamic "default_action" {
    for_each = local.enable_https && !local.restrict_hosts ? [1] : []

    content {
      type = "redirect"

      redirect {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }

  dynamic "default_action" {
    for_each = local.restrict_hosts ? [1] : []

    content {
      type = "fixed-response"

      fixed_response {
        content_type = "text/plain"
        message_body = "Forbidden"
        status_code  = "403"
      }
    }
  }

  dynamic "default_action" {
    for_each = local.enable_https ? [] : [1]

    content {
      type             = "forward"
      target_group_arn = aws_lb_target_group.this.arn
    }
  }

  tags = {
    Name = "${module.naming.names["alb"]}-http"
  }
}

resource "aws_lb_listener_rule" "http_redirect_allowed_hosts" {
  count = local.restrict_hosts ? 1 : 0

  listener_arn = aws_lb_listener.http.arn
  priority     = 1

  action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }

  condition {
    host_header {
      values = var.allowed_host_headers
    }
  }
}

resource "aws_lb_listener" "https" {
  count = local.enable_https ? 1 : 0

  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = var.ssl_policy
  certificate_arn   = var.certificate_arn

  dynamic "default_action" {
    for_each = local.restrict_hosts ? [] : [1]

    content {
      type             = "forward"
      target_group_arn = aws_lb_target_group.this.arn
    }
  }

  dynamic "default_action" {
    for_each = local.restrict_hosts ? [1] : []

    content {
      type = "fixed-response"

      fixed_response {
        content_type = "text/plain"
        message_body = "Forbidden"
        status_code  = "403"
      }
    }
  }

  tags = {
    Name = "${module.naming.names["alb"]}-https"
  }

  lifecycle {
    precondition {
      condition     = var.ssl_policy != null
      error_message = "ssl_policy is required when certificate_arn is set."
    }
  }
}

resource "aws_lb_listener_rule" "https_app_root_redirect" {
  count = local.enable_https && local.restrict_hosts && var.app_root_redirect != null ? 1 : 0

  listener_arn = aws_lb_listener.https[0].arn
  priority     = 1

  action {
    type = "redirect"

    redirect {
      host        = var.app_root_redirect.destination_hostname
      path        = "/#{path}"
      port        = "443"
      protocol    = "HTTPS"
      query       = "#{query}"
      status_code = var.app_root_redirect.status_code
    }
  }

  condition {
    host_header {
      values = [var.app_root_redirect.source_host_header]
    }
  }

  condition {
    path_pattern {
      values = ["/"]
    }
  }
}

resource "aws_lb_listener_rule" "https_allowed_hosts" {
  count = local.restrict_hosts ? 1 : 0

  listener_arn = aws_lb_listener.https[0].arn
  priority     = var.app_root_redirect != null ? 2 : 1

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }

  condition {
    host_header {
      values = var.allowed_host_headers
    }
  }
}

resource "aws_lb_listener_certificate" "additional" {
  for_each = local.enable_https ? toset(var.additional_certificate_arns) : toset([])

  listener_arn    = aws_lb_listener.https[0].arn
  certificate_arn = each.value
}

resource "aws_wafv2_web_acl_association" "this" {
  count = var.associate_web_acl ? 1 : 0

  resource_arn = aws_lb.this.arn
  web_acl_arn  = var.web_acl_arn

  lifecycle {
    precondition {
      condition     = !var.associate_web_acl || var.web_acl_arn != null
      error_message = "associate_web_acl is true but web_acl_arn is null."
    }
  }
}
