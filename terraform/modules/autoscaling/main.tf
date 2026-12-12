
terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

locals {
  resource_tags = {
    Name        = "${var.project_name}-app"
    Project     = "ReleaseGuard"
    Course      = "IT317E"
    UseCase     = "UC03"
    Environment = "prod"
    ManagedBy   = "Terraform"
    Owner       = "Member1"
  }
}

resource "aws_autoscaling_group" "blue" {
  name = "${var.project_name}-blue-asg"

  min_size         = var.min_size
  desired_capacity = var.desired_capacity
  max_size         = var.max_size

  vpc_zone_identifier = var.public_subnet_ids

  health_check_type         = "EC2"
  health_check_grace_period = 300

  target_group_arns = [
    var.target_group_arn
  ]

  launch_template {
    id      = var.launch_template_id
    version = tostring(var.launch_template_version)
  }

  force_delete = false

  wait_for_capacity_timeout = "10m"

  dynamic "tag" {
    for_each = local.resource_tags

    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }
}
