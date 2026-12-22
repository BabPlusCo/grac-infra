# ---------------------------------------------------------------------------
# cloudfront-alarms — 5xx alarm for the media distribution.
#
# CloudFront publishes its metrics only in us-east-1, so this module must be
# instantiated with the us-east-1 provider:
#
#     providers = { aws = aws.us_east_1 }
#
# The SNS topic (in us-east-1) is created outside OpenTofu; this module only
# attaches the policy that lets CloudWatch publish to it.
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

module "naming" {
  source         = "../naming"
  client_name    = var.client_name
  environment    = var.environment
  resource_types = ["alarm-cf-media-5xx"]
}

resource "aws_sns_topic_policy" "alarms" {
  arn = var.sns_topic_arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowAccountOwner"
        Effect    = "Allow"
        Principal = { AWS = "*" }
        Action = [
          "SNS:GetTopicAttributes",
          "SNS:SetTopicAttributes",
          "SNS:AddPermission",
          "SNS:RemovePermission",
          "SNS:DeleteTopic",
          "SNS:Subscribe",
          "SNS:ListSubscriptionsByTopic",
          "SNS:Publish",
        ]
        Resource  = var.sns_topic_arn
        Condition = { StringEquals = { "AWS:SourceOwner" = data.aws_caller_identity.current.account_id } }
      },
      {
        Sid       = "AllowCloudWatchAlarms"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = "SNS:Publish"
        Resource  = var.sns_topic_arn
        Condition = {
          ArnLike = {
            "aws:SourceArn" = "arn:aws:cloudwatch:us-east-1:${data.aws_caller_identity.current.account_id}:alarm:*"
          }
        }
      },
    ]
  })
}

# Fires when more than error_rate_threshold percent of requests fail with a 5xx
# for 2 consecutive 5-minute periods, and only when there was real traffic.
resource "aws_cloudwatch_metric_alarm" "media_5xx" {
  alarm_name          = module.naming.names["alarm-cf-media-5xx"]
  alarm_description   = "Media CloudFront 5xx error rate above ${var.error_rate_threshold}% (S3 origin, access policy or certificate problem)"
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.error_rate_threshold
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "effective_rate"
    expression  = "IF(requests >= ${var.min_requests}, rate, 0)"
    label       = "5xx error rate (percent, only with traffic)"
    return_data = true
  }

  metric_query {
    id = "rate"
    metric {
      namespace   = "AWS/CloudFront"
      metric_name = "5xxErrorRate"
      period      = 300
      stat        = "Average"
      dimensions = {
        DistributionId = var.distribution_id
        Region         = "Global"
      }
    }
  }

  metric_query {
    id = "requests"
    metric {
      namespace   = "AWS/CloudFront"
      metric_name = "Requests"
      period      = 300
      stat        = "Sum"
      dimensions = {
        DistributionId = var.distribution_id
        Region         = "Global"
      }
    }
  }

  alarm_actions = [var.sns_topic_arn]
  ok_actions    = [var.sns_topic_arn]

  tags = {
    Name = module.naming.names["alarm-cf-media-5xx"]
  }

  depends_on = [aws_sns_topic_policy.alarms]
}
