
variable "alb_arn_suffix" {
  type = string
}

variable "target_group_arn_suffix" {
  type = string
}

locals {
  alert_tags = {
    Project     = "ReleaseGuard"
    Course      = "IT317E"
    UseCase     = "UC03"
    Environment = "prod"
    ManagedBy   = "Terraform"
    Owner       = "Member1"
  }
}

resource "aws_sns_topic" "alerts" {
  name = "releaseguard-alerts"
  tags = local.alert_tags
}


resource "aws_sns_topic_policy" "alerts" {
  arn = aws_sns_topic.alerts.arn

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "AccountOwnerAccess"
        Effect = "Allow"

        Principal = {
          AWS = "arn:aws:iam::398915901504:root"
        }

        Action = [
          "sns:GetTopicAttributes",
          "sns:SetTopicAttributes",
          "sns:AddPermission",
          "sns:RemovePermission",
          "sns:DeleteTopic",
          "sns:Subscribe",
          "sns:ListSubscriptionsByTopic",
          "sns:Publish"
        ]

        Resource = aws_sns_topic.alerts.arn
      },
      {
        Sid    = "AllowReleaseGuardCloudWatchAlarms"
        Effect = "Allow"

        Principal = {
          Service = "cloudwatch.amazonaws.com"
        }

        Action   = "sns:Publish"
        Resource = aws_sns_topic.alerts.arn

        Condition = {
          StringEquals = {
            "aws:SourceAccount" = "398915901504"
          }

          ArnLike = {
            "aws:SourceArn" = "arn:aws:cloudwatch:ap-south-1:398915901504:alarm:releaseguard-*"
          }
        }
      }
    ]
  })
}

resource "aws_cloudwatch_metric_alarm" "no_healthy_targets" {
  alarm_name          = "releaseguard-no-healthy-targets"
  alarm_description   = "No healthy application targets for two consecutive minutes"
  comparison_operator = "LessThanThreshold"

  namespace   = "AWS/ApplicationELB"
  metric_name = "HealthyHostCount"
  statistic   = "Maximum"

  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  threshold           = 1

  treat_missing_data = "missing"

  dimensions = {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = var.target_group_arn_suffix
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]

  depends_on = [aws_sns_topic_policy.alerts]

  tags = local.alert_tags
}

resource "aws_cloudwatch_metric_alarm" "target_5xx" {
  alarm_name          = "releaseguard-target-5xx"
  alarm_description   = "Elevated backend HTTP 5xx responses"
  comparison_operator = "GreaterThanOrEqualToThreshold"

  namespace   = "AWS/ApplicationELB"
  metric_name = "HTTPCode_Target_5XX_Count"
  statistic   = "Sum"

  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  threshold           = 5

  treat_missing_data = "notBreaching"

  dimensions = {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = var.target_group_arn_suffix
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]

  depends_on = [aws_sns_topic_policy.alerts]

  tags = local.alert_tags
}

output "alerts_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "deployment_alarm_names" {
  value = [
    aws_cloudwatch_metric_alarm.no_healthy_targets.alarm_name,
    aws_cloudwatch_metric_alarm.target_5xx.alarm_name
  ]
}
