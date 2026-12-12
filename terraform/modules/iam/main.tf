
terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

data "aws_caller_identity" "current" {}

# EC2 service role
resource "aws_iam_role" "ec2" {
  name = "${var.project_name}-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [{
      Effect = "Allow"

      Principal = {
        Service = "ec2.amazonaws.com"
      }

      Action = "sts:AssumeRole"
    }]
  })
}

# Systems Manager connectivity
resource "aws_iam_role_policy_attachment" "ec2_ssm" {
  role = aws_iam_role.ec2.name

  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Download deployment ZIP artifacts
resource "aws_iam_role_policy_attachment" "ec2_artifacts" {
  role = aws_iam_role.ec2.name

  policy_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/ReleaseGuard-EC2-ArtifactRead"
}

# EC2 instance profile
resource "aws_iam_instance_profile" "ec2" {
  name = "${var.project_name}-ec2-profile"
  role = aws_iam_role.ec2.name

  depends_on = [
    aws_iam_role_policy_attachment.ec2_ssm,
    aws_iam_role_policy_attachment.ec2_artifacts
  ]
}

# CodeDeploy service role
resource "aws_iam_role" "codedeploy" {
  name = "${var.project_name}-codedeploy-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [{
      Effect = "Allow"

      Principal = {
        Service = "codedeploy.amazonaws.com"
      }

      Action = "sts:AssumeRole"
    }]
  })
}

# Standard EC2 CodeDeploy permissions
resource "aws_iam_role_policy_attachment" "codedeploy_base" {
  role = aws_iam_role.codedeploy.name

  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSCodeDeployRole"
}

# Additional Launch Template permissions
resource "aws_iam_role_policy_attachment" "codedeploy_launch_template" {
  role = aws_iam_role.codedeploy.name

  policy_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/ReleaseGuard-CodeDeploy-LaunchTemplate"
}


resource "aws_iam_role_policy_attachment" "ec2_cloudwatch" {
  role = aws_iam_role.ec2.name

  policy_arn = "arn:aws:iam::398915901504:policy/ReleaseGuard-EC2-CloudWatchLogs"
}
