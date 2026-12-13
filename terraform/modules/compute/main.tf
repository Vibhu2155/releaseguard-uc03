
terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

data "aws_ami" "selected" {
  owners = ["amazon"]

  filter {
    name   = "image-id"
    values = [var.ami_id]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

locals {
  resource_tags = {
    Project     = "ReleaseGuard"
    Course      = "IT317E"
    UseCase     = "UC03"
    Environment = "prod"
    ManagedBy   = "Terraform"
    Owner       = "Member1"
  }
}

resource "aws_launch_template" "app" {
  name        = "${var.project_name}-launch-template"
  description = "ReleaseGuard blue-green EC2 configuration"

  image_id      = data.aws_ami.selected.id
  instance_type = var.instance_type

  iam_instance_profile {
    name = var.instance_profile_name
  }

  network_interfaces {
    device_index                = 0
    associate_public_ip_address = true

    security_groups = [
      var.ec2_security_group_id
    ]

    delete_on_termination = true
  }

  block_device_mappings {
    device_name = data.aws_ami.selected.root_device_name

    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  credit_specification {
    cpu_credits = "standard"
  }

  user_data = base64encode(
    replace(
      file("${path.module}/userdata.sh"),
      "\r\n",
      "\n"
    )
  )

  tag_specifications {
    resource_type = "instance"

    tags = merge(local.resource_tags, {
      Name = "${var.project_name}-app"
    })
  }

  tag_specifications {
    resource_type = "volume"

    tags = merge(local.resource_tags, {
      Name = "${var.project_name}-root-volume"
    })
  }

  tags = merge(local.resource_tags, {
    Name = "${var.project_name}-launch-template"
  })
}
