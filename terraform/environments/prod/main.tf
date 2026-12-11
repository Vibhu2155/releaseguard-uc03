resource "terraform_data" "project_metadata" {
  input = {
    project     = "ReleaseGuard"
    environment = "prod"
    region      = "ap-south-1"
    course      = "IT317E"
    use_case    = "UC03"
  }
}

output "project_metadata" {
  value = terraform_data.project_metadata.output
}

module "networking" {
  source = "../../modules/networking"

  project_name = "releaseguard"
  vpc_cidr     = "10.0.0.0/16"

  public_subnet_cidrs = [
    "10.0.1.0/24",
    "10.0.2.0/24"
  ]
}

output "vpc_id" {
  value = module.networking.vpc_id
}

output "public_subnet_ids" {
  value = module.networking.public_subnet_ids
}

output "availability_zones" {
  value = module.networking.availability_zones
}

output "internet_gateway_id" {
  value = module.networking.internet_gateway_id
}

output "public_route_table_id" {
  value = module.networking.public_route_table_id
}

module "security" {
  source = "../../modules/security"

  project_name = "releaseguard"
  vpc_id       = module.networking.vpc_id
  app_port     = 8080
}

output "alb_security_group_id" {
  value = module.security.alb_security_group_id
}

output "ec2_security_group_id" {
  value = module.security.ec2_security_group_id
}


module "iam" {
  source = "../../modules/iam"

  project_name = "releaseguard"
}

output "ec2_role_arn" {
  value = module.iam.ec2_role_arn
}

output "ec2_instance_profile_name" {
  value = module.iam.ec2_instance_profile_name
}

output "ec2_instance_profile_arn" {
  value = module.iam.ec2_instance_profile_arn
}

output "codedeploy_role_arn" {
  value = module.iam.codedeploy_role_arn
}

