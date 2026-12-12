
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

  deployment_config_name = "CodeDeployDefault.AllAtOnce"

  autoscaling_groups = [
    var.autoscaling_group_name
  ]

  deployment_style {
    deployment_type   = "IN_PLACE"
    deployment_option = "WITHOUT_TRAFFIC_CONTROL"
  }


  tags = local.tags
}
