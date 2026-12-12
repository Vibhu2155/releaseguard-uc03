
terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

locals {
  tags = {
    Project     = "ReleaseGuard"
    Course      = "IT317E"
    UseCase     = "UC03"
    Environment = "prod"
    ManagedBy   = "Terraform"
    Owner       = "Member1"
  }
}

resource "aws_codedeploy_app" "this" {
  name             = var.application_name
  compute_platform = "Server"

  tags = local.tags
}

resource "aws_codedeploy_deployment_group" "this" {
  app_name              = aws_codedeploy_app.this.name
  deployment_group_name = var.deployment_group_name
  service_role_arn      = var.service_role_arn

  deployment_config_name = "CodeDeployDefault.OneAtATime"

  autoscaling_groups = [
    var.autoscaling_group_name
  ]

  deployment_style {
    deployment_type   = "BLUE_GREEN"
    deployment_option = "WITH_TRAFFIC_CONTROL"
  }

  blue_green_deployment_config {
    green_fleet_provisioning_option {
      action = "COPY_AUTO_SCALING_GROUP"
    }

    deployment_ready_option {
      action_on_timeout = "CONTINUE_DEPLOYMENT"
    }

    terminate_blue_instances_on_deployment_success {
      action                           = "TERMINATE"
      termination_wait_time_in_minutes = 10
    }
  }

  load_balancer_info {
    target_group_info {
      name = var.target_group_name
    }
  }

  alarm_configuration {
    enabled                   = true
    ignore_poll_alarm_failure = false
    alarms                    = var.deployment_alarm_names
  }

  auto_rollback_configuration {
    enabled = true

    events = [
      "DEPLOYMENT_FAILURE",
      "DEPLOYMENT_STOP_ON_ALARM"
    ]
  }

  trigger_configuration {
    trigger_name       = "releaseguard-deployment-notifications"
    trigger_target_arn = var.alerts_topic_arn

    trigger_events = [
      "DeploymentStart",
      "DeploymentSuccess",
      "DeploymentFailure",
      "DeploymentStop",
      "DeploymentRollback"
    ]
  }

  lifecycle {
    ignore_changes = [
      autoscaling_groups
    ]
  }

  tags = local.tags
}
