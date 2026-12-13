
terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

# Application Load Balancer security group
resource "aws_security_group" "alb" {
  name        = "${var.project_name}-alb-sg"
  description = "Public HTTP access to ReleaseGuard ALB"
  vpc_id      = var.vpc_id

  tags = {
    Name = "${var.project_name}-alb-sg"
  }
}

# EC2 application security group
resource "aws_security_group" "ec2" {
  name        = "${var.project_name}-ec2-sg"
  description = "Restrict application access to ReleaseGuard ALB"
  vpc_id      = var.vpc_id

  tags = {
    Name = "${var.project_name}-ec2-sg"
  }
}

# Internet users can access the ALB over HTTP
resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id

  description = "Public HTTP access"
  cidr_ipv4   = "0.0.0.0/0"
  from_port   = 80
  to_port     = 80
  ip_protocol = "tcp"
}

# ALB can forward requests and health checks to EC2
resource "aws_vpc_security_group_egress_rule" "alb_to_ec2" {
  security_group_id = aws_security_group.alb.id

  description                  = "Application and health check traffic"
  referenced_security_group_id = aws_security_group.ec2.id

  from_port   = var.app_port
  to_port     = var.app_port
  ip_protocol = "tcp"
}

# EC2 accepts application traffic only from the ALB
resource "aws_vpc_security_group_ingress_rule" "ec2_from_alb" {
  security_group_id = aws_security_group.ec2.id

  description                  = "Application traffic from ALB only"
  referenced_security_group_id = aws_security_group.alb.id

  from_port   = var.app_port
  to_port     = var.app_port
  ip_protocol = "tcp"
}

# EC2 can reach AWS services and HTTPS package repositories
resource "aws_vpc_security_group_egress_rule" "ec2_https" {
  security_group_id = aws_security_group.ec2.id

  description = "Outbound HTTPS for AWS services and packages"
  cidr_ipv4   = "0.0.0.0/0"
  from_port   = 443
  to_port     = 443
  ip_protocol = "tcp"
}
