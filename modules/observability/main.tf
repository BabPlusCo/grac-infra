# ---------------------------------------------------------------------------
# observability — CloudWatch dashboard + critical alarms.
# SNS topic is created outside OpenTofu; this module attaches a publish policy
# for CloudWatch and points every alarm at it.
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

module "naming" {
  source      = "../naming"
  client_name = var.client_name
  environment = var.environment

  resource_types = concat(
    ["dashboard"],
    [for key in keys(local.alarms) : "alarm-${key}"],
  )
}

locals {
  sns_actions = [var.sns_topic_arn]

  alb_dimensions = {
    LoadBalancer = var.alb_arn_suffix
  }

  alb_target_dimensions = {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = var.target_group_arn_suffix
  }

  redis_primary_id = "${var.redis_replication_group_id}-001"

  base_alarms = {
    alb-unhealthy-hosts = {
      description         = "ALB has unhealthy targets"
      namespace           = "AWS/ApplicationELB"
      metric_name         = "UnHealthyHostCount"
      dimensions          = local.alb_target_dimensions
      statistic           = "Maximum"
      extended_statistic  = null
      period              = 60
      evaluation_periods  = 2
      datapoints_to_alarm = 2
      threshold           = 1
      comparison_operator = "GreaterThanOrEqualToThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = true
    }

    alb-target-5xx = {
      description         = "Application 5xx from targets"
      namespace           = "AWS/ApplicationELB"
      metric_name         = "HTTPCode_Target_5XX_Count"
      dimensions          = local.alb_target_dimensions
      statistic           = "Sum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 1
      datapoints_to_alarm = 1
      threshold           = var.target_5xx_threshold
      comparison_operator = "GreaterThanOrEqualToThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = true
    }

    alb-elb-5xx = {
      description         = "ALB-generated 5xx"
      namespace           = "AWS/ApplicationELB"
      metric_name         = "HTTPCode_ELB_5XX_Count"
      dimensions          = local.alb_dimensions
      statistic           = "Sum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 1
      datapoints_to_alarm = 1
      threshold           = var.elb_5xx_threshold
      comparison_operator = "GreaterThanOrEqualToThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = true
    }

    web-healthy-hosts-low = {
      description         = "Web healthy hosts below minimum capacity"
      namespace           = "AWS/ApplicationELB"
      metric_name         = "HealthyHostCount"
      dimensions          = local.alb_target_dimensions
      statistic           = "Average"
      extended_statistic  = null
      period              = 60
      evaluation_periods  = 3
      datapoints_to_alarm = 3
      threshold           = var.ecs_web_min_capacity
      comparison_operator = "LessThanThreshold"
      treat_missing_data  = "breaching"
      notify_insufficient = true
    }

    web-running-tasks = {
      description = "Web running tasks below minimum (${var.ecs_web_min_capacity})"
      namespace   = "ECS/ContainerInsights"
      metric_name = "RunningTaskCount"
      dimensions = {
        ClusterName = var.ecs_cluster_name
        ServiceName = var.ecs_web_service_name
      }
      statistic           = "Average"
      extended_statistic  = null
      period              = 60
      evaluation_periods  = 3
      datapoints_to_alarm = 3
      threshold           = var.ecs_web_min_capacity
      comparison_operator = "LessThanThreshold"
      treat_missing_data  = "breaching"
      notify_insufficient = true
    }

    worker-running-tasks = {
      description = "Worker running tasks below minimum (${var.ecs_worker_min_capacity})"
      namespace   = "ECS/ContainerInsights"
      metric_name = "RunningTaskCount"
      dimensions = {
        ClusterName = var.ecs_cluster_name
        ServiceName = var.ecs_worker_service_name
      }
      statistic           = "Average"
      extended_statistic  = null
      period              = 60
      evaluation_periods  = 3
      datapoints_to_alarm = 3
      threshold           = var.ecs_worker_min_capacity
      comparison_operator = "LessThanThreshold"
      treat_missing_data  = "breaching"
      notify_insufficient = true
    }

    rds-cpu = {
      description = "RDS CPU above ${var.rds_cpu_threshold}%"
      namespace   = "AWS/RDS"
      metric_name = "CPUUtilization"
      dimensions = {
        DBInstanceIdentifier = var.rds_instance_identifier
      }
      statistic           = "Average"
      extended_statistic  = null
      period              = 60
      evaluation_periods  = 15
      datapoints_to_alarm = 15
      threshold           = var.rds_cpu_threshold
      comparison_operator = "GreaterThanThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = true
    }

    rds-free-storage = {
      description = "RDS free storage below threshold"
      namespace   = "AWS/RDS"
      metric_name = "FreeStorageSpace"
      dimensions = {
        DBInstanceIdentifier = var.rds_instance_identifier
      }
      statistic           = "Minimum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 2
      datapoints_to_alarm = 2
      threshold           = var.rds_free_storage_bytes_threshold
      comparison_operator = "LessThanThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = true
    }
    rds-freeable-memory = {
      description = "RDS freeable memory below threshold"
      namespace   = "AWS/RDS"
      metric_name = "FreeableMemory"
      dimensions = {
        DBInstanceIdentifier = var.rds_instance_identifier
      }
      statistic           = "Average"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 3
      datapoints_to_alarm = 3
      threshold           = var.rds_freeable_memory_bytes_threshold
      comparison_operator = "LessThanThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = true
    }
    rds-connections = {
      description = "RDS connection count above threshold"
      namespace   = "AWS/RDS"
      metric_name = "DatabaseConnections"
      dimensions = {
        DBInstanceIdentifier = var.rds_instance_identifier
      }
      statistic           = "Maximum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 2
      datapoints_to_alarm = 2
      threshold           = var.rds_connections_threshold
      comparison_operator = "GreaterThanThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = true
    }
    redis-memory = {
      description = "Redis memory usage above threshold"
      namespace   = "AWS/ElastiCache"
      metric_name = "DatabaseMemoryUsagePercentage"
      dimensions = {
        CacheClusterId = local.redis_primary_id
      }
      statistic           = "Maximum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 3
      datapoints_to_alarm = 3
      threshold           = var.redis_memory_percent_threshold
      comparison_operator = "GreaterThanThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = true
    }
    redis-evictions = {
      description = "Redis is evicting keys (sessions and queues at risk)"
      namespace   = "AWS/ElastiCache"
      metric_name = "Evictions"
      dimensions = {
        CacheClusterId = local.redis_primary_id
      }
      statistic           = "Sum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 1
      datapoints_to_alarm = 1
      threshold           = var.redis_evictions_threshold
      comparison_operator = "GreaterThanThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = true
    }
  }

  # Scheduler: EventBridge fires the rule every minute; fewer than 3 triggers in
  # 5 minutes means schedule:run has stopped.
  scheduler_alarms = var.scheduler_rule_name != null ? {
    scheduler-not-firing = {
      description = "Laravel scheduler rule is not firing every minute"
      namespace   = "AWS/Events"
      metric_name = "TriggeredRules"
      dimensions = {
        RuleName = var.scheduler_rule_name
      }
      statistic           = "Sum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 2
      datapoints_to_alarm = 2
      threshold           = 3
      comparison_operator = "LessThanThreshold"
      treat_missing_data  = "breaching"
      notify_insufficient = true
    }
    scheduler-failed-invocations = {
      description = "Scheduler rule failed to start tasks"
      namespace   = "AWS/Events"
      metric_name = "FailedInvocations"
      dimensions = {
        RuleName = var.scheduler_rule_name
      }
      statistic           = "Sum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 1
      datapoints_to_alarm = 1
      threshold           = 3
      comparison_operator = "GreaterThanOrEqualToThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = false
    }
  } : {}

  waf_alarms = var.waf_web_acl_name != null ? {
    waf-blocked-spike = {
      description = "WAF blocking an unusual number of requests (possible attack)"
      namespace   = "AWS/WAFV2"
      metric_name = "BlockedRequests"
      dimensions = {
        WebACL = var.waf_web_acl_name
        Region = var.aws_region
        Rule   = "ALL"
      }
      statistic           = "Sum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 1
      datapoints_to_alarm = 1
      threshold           = var.waf_blocked_requests_threshold
      comparison_operator = "GreaterThanThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = false
    }
  } : {}

  # Pipeline executions are infrequent. INSUFFICIENT_DATA is the idle state and
  # would email constantly if wired like the other alarms.
  pipeline_alarm = var.pipeline_name != null ? {
    pipeline-failed = {
      description = "CodePipeline execution failed"
      namespace   = "AWS/CodePipeline"
      metric_name = "PipelineExecutionFailure"
      dimensions = {
        PipelineName = var.pipeline_name
      }
      statistic           = "Sum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 1
      datapoints_to_alarm = 1
      threshold           = 1
      comparison_operator = "GreaterThanOrEqualToThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = false
    }
  } : {}

  # SES account-level reputation metrics (AWS/SES, no dimensions). They only
  # publish while mail is being sent, so missing data is not breaching and
  # INSUFFICIENT_DATA is not notified. Thresholds sit below SES's own warning
  # levels (bounce 5% / complaint 0.1%; review at 10% / 0.5%).
  ses_alarms = var.ses_alarms_enabled ? {
    ses-bounce-rate = {
      description         = "SES bounce rate approaching the review threshold"
      namespace           = "AWS/SES"
      metric_name         = "Reputation.BounceRate"
      dimensions          = {}
      statistic           = "Maximum"
      extended_statistic  = null
      period              = 3600
      evaluation_periods  = 1
      datapoints_to_alarm = 1
      threshold           = var.ses_bounce_rate_threshold
      comparison_operator = "GreaterThanThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = false
    }
    ses-complaint-rate = {
      description         = "SES complaint rate approaching the review threshold"
      namespace           = "AWS/SES"
      metric_name         = "Reputation.ComplaintRate"
      dimensions          = {}
      statistic           = "Maximum"
      extended_statistic  = null
      period              = 3600
      evaluation_periods  = 1
      datapoints_to_alarm = 1
      threshold           = var.ses_complaint_rate_threshold
      comparison_operator = "GreaterThanThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = false
    }
    ses-rejected = {
      description         = "SES rejected outgoing mail (e.g. virus detected or sending paused)"
      namespace           = "AWS/SES"
      metric_name         = "Reject"
      dimensions          = {}
      statistic           = "Sum"
      extended_statistic  = null
      period              = 300
      evaluation_periods  = 1
      datapoints_to_alarm = 1
      threshold           = 1
      comparison_operator = "GreaterThanOrEqualToThreshold"
      treat_missing_data  = "notBreaching"
      notify_insufficient = false
    }
  } : {}

  alarms = merge(local.base_alarms, local.pipeline_alarm, local.ses_alarms, local.scheduler_alarms, local.waf_alarms)

  base_dashboard_widgets = [
    {
      title      = "ALB healthy hosts"
      namespace  = "AWS/ApplicationELB"
      metric     = "HealthyHostCount"
      dimensions = local.alb_target_dimensions
      stat       = "Average"
    },
    {
      title      = "ALB unhealthy hosts"
      namespace  = "AWS/ApplicationELB"
      metric     = "UnHealthyHostCount"
      dimensions = local.alb_target_dimensions
      stat       = "Maximum"
    },
    {
      title      = "ALB request count"
      namespace  = "AWS/ApplicationELB"
      metric     = "RequestCount"
      dimensions = local.alb_dimensions
      stat       = "Sum"
    },
    {
      title      = "Target 5xx"
      namespace  = "AWS/ApplicationELB"
      metric     = "HTTPCode_Target_5XX_Count"
      dimensions = local.alb_target_dimensions
      stat       = "Sum"
    },
    {
      title      = "Target response time p95"
      namespace  = "AWS/ApplicationELB"
      metric     = "TargetResponseTime"
      dimensions = local.alb_target_dimensions
      stat       = "p95"
    },
    {
      title     = "ECS web CPU"
      namespace = "AWS/ECS"
      metric    = "CPUUtilization"
      dimensions = {
        ClusterName = var.ecs_cluster_name
        ServiceName = var.ecs_web_service_name
      }
      stat = "Average"
    },
    {
      title     = "ECS worker CPU"
      namespace = "AWS/ECS"
      metric    = "CPUUtilization"
      dimensions = {
        ClusterName = var.ecs_cluster_name
        ServiceName = var.ecs_worker_service_name
      }
      stat = "Average"
    },
    {
      title     = "ECS web running tasks"
      namespace = "ECS/ContainerInsights"
      metric    = "RunningTaskCount"
      dimensions = {
        ClusterName = var.ecs_cluster_name
        ServiceName = var.ecs_web_service_name
      }
      stat = "Average"
    },
    {
      title     = "ECS worker running tasks"
      namespace = "ECS/ContainerInsights"
      metric    = "RunningTaskCount"
      dimensions = {
        ClusterName = var.ecs_cluster_name
        ServiceName = var.ecs_worker_service_name
      }
      stat = "Average"
    },
    {
      title     = "RDS CPU"
      namespace = "AWS/RDS"
      metric    = "CPUUtilization"
      dimensions = {
        DBInstanceIdentifier = var.rds_instance_identifier
      }
      stat = "Average"
    },
    {
      title     = "RDS connections"
      namespace = "AWS/RDS"
      metric    = "DatabaseConnections"
      dimensions = {
        DBInstanceIdentifier = var.rds_instance_identifier
      }
      stat = "Average"
    },
    {
      title     = "Redis engine CPU"
      namespace = "AWS/ElastiCache"
      metric    = "EngineCPUUtilization"
      dimensions = {
        CacheClusterId = local.redis_primary_id
      }
      stat = "Average"
    },
    {
      title      = "ALB 5xx"
      namespace  = "AWS/ApplicationELB"
      metric     = "HTTPCode_ELB_5XX_Count"
      dimensions = local.alb_dimensions
      stat       = "Sum"
    },
  ]

  waf_dashboard_widgets = var.waf_web_acl_name != null ? [
    {
      title     = "WAF blocked requests"
      namespace = "AWS/WAFV2"
      metric    = "BlockedRequests"
      dimensions = {
        WebACL = var.waf_web_acl_name
        Region = var.aws_region
        Rule   = "ALL"
      }
      stat = "Sum"
    },
  ] : []

  dashboard_widgets = concat(local.base_dashboard_widgets, local.waf_dashboard_widgets)
}

resource "aws_sns_topic_policy" "alarms" {
  arn = var.sns_topic_arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowAccountOwner"
        Effect = "Allow"
        Principal = {
          AWS = "*"
        }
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
        Resource = var.sns_topic_arn
        Condition = {
          StringEquals = {
            "AWS:SourceOwner" = data.aws_caller_identity.current.account_id
          }
        }
      },
      {
        Sid    = "AllowCloudWatchAlarms"
        Effect = "Allow"
        Principal = {
          Service = "cloudwatch.amazonaws.com"
        }
        Action   = "SNS:Publish"
        Resource = var.sns_topic_arn
        Condition = {
          ArnLike = {
            "aws:SourceArn" = "arn:aws:cloudwatch:${var.aws_region}:${data.aws_caller_identity.current.account_id}:alarm:*"
          }
        }
      },
      # Lets the GuardDuty EventBridge rule created by
      # scripts/enable-account-security.sh publish findings. SNS does not
      # support a Condition on a statement that lets EventBridge publish.
      {
        Sid    = "AllowEventBridgeFindings"
        Effect = "Allow"
        Principal = {
          Service = "events.amazonaws.com"
        }
        Action   = "SNS:Publish"
        Resource = var.sns_topic_arn
      },
    ]
  })
}

resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = local.alarms

  alarm_name          = module.naming.names["alarm-${each.key}"]
  alarm_description   = each.value.description
  namespace           = each.value.namespace
  metric_name         = each.value.metric_name
  dimensions          = each.value.dimensions
  statistic           = each.value.extended_statistic == null ? each.value.statistic : null
  extended_statistic  = each.value.extended_statistic
  period              = each.value.period
  evaluation_periods  = each.value.evaluation_periods
  datapoints_to_alarm = each.value.datapoints_to_alarm
  threshold           = each.value.threshold
  comparison_operator = each.value.comparison_operator
  treat_missing_data  = each.value.treat_missing_data

  alarm_actions             = local.sns_actions
  ok_actions                = local.sns_actions
  insufficient_data_actions = each.value.notify_insufficient ? local.sns_actions : []

  tags = {
    Name = module.naming.names["alarm-${each.key}"]
  }

  depends_on = [aws_sns_topic_policy.alarms]
}

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = module.naming.names["dashboard"]

  dashboard_body = jsonencode({
    widgets = [
      for index, widget in local.dashboard_widgets : {
        type   = "metric"
        x      = (index % 3) * 8
        y      = floor(index / 3) * 6
        width  = 8
        height = 6
        properties = {
          title  = widget.title
          region = var.aws_region
          view   = "timeSeries"
          stat   = widget.stat
          period = 60
          metrics = [
            concat(
              [widget.namespace, widget.metric],
              flatten([for key, value in widget.dimensions : [key, value]]),
            )
          ]
        }
      }
    ]
  })
}
