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


module "compute" {
  source = "../../modules/compute"

  project_name  = "releaseguard"
  ami_id        = "ami-09a29275b0463f8dd"
  instance_type = "t3.micro"

  ec2_security_group_id = module.security.ec2_security_group_id
  instance_profile_name = module.iam.ec2_instance_profile_name
}

output "launch_template_id" {
  value = module.compute.launch_template_id
}

output "launch_template_version" {
  value = module.compute.launch_template_version
}

output "ami_id" {
  value = module.compute.ami_id
}

output "instance_type" {
  value = module.compute.instance_type
}


module "loadbalancer" {
  source = "../../modules/loadbalancer"

  project_name          = "releaseguard"
  vpc_id                = module.networking.vpc_id
  public_subnet_ids     = module.networking.public_subnet_ids
  alb_security_group_id = module.security.alb_security_group_id

  application_port  = 8080
  health_check_path = "/health"
}

output "alb_arn" {
  value = module.loadbalancer.alb_arn
}

output "alb_dns_name" {
  value = module.loadbalancer.alb_dns_name
}

output "target_group_arn" {
  value = module.loadbalancer.target_group_arn
}

output "target_group_name" {
  value = module.loadbalancer.target_group_name
}

output "listener_arn" {
  value = module.loadbalancer.listener_arn
}

output "application_url" {
  value = module.loadbalancer.application_url
}


module "monitoring" {
  source = "../../modules/monitoring"

  alb_arn_suffix = trimprefix(
    split(":", module.loadbalancer.alb_arn)[5],
    "loadbalancer/"
  )

  target_group_arn_suffix = split(
    ":",
    module.loadbalancer.target_group_arn
  )[5]
}

output "application_log_group_name" {
  value = module.monitoring.application_log_group_name
}

output "application_log_group_arn" {
  value = module.monitoring.application_log_group_arn
}


module "storage" {
  source = "../../modules/storage"

  bucket_name = "releaseguard-artifacts-398915901504"
}

output "artifact_bucket_name" {
  value = module.storage.artifact_bucket_name
}

output "artifact_bucket_arn" {
  value = module.storage.artifact_bucket_arn
}


# The initial ASG was provisioned by Terraform.
# CodeDeploy owns the replaceable fleet after handover.

removed {
  from = module.autoscaling

  lifecycle {
    destroy = false
  }
}





module "codedeploy" {
  source = "../../modules/codedeploy"

  application_name      = "releaseguard-app"
  deployment_group_name = "releaseguard-prod"

  service_role_arn = module.iam.codedeploy_role_arn

  autoscaling_group_name = "releaseguard-blue-asg"

  target_group_name = module.loadbalancer.target_group_name

  deployment_alarm_names = module.monitoring.deployment_alarm_names

  alerts_topic_arn = module.monitoring.alerts_topic_arn

  depends_on = [
    module.iam,
    module.storage,
    module.loadbalancer,
    module.monitoring
  ]
}



output "codedeploy_application_name" {
  value = module.codedeploy.application_name
}

output "codedeploy_application_arn" {
  value = module.codedeploy.application_arn
}

output "codedeploy_deployment_group_name" {
  value = module.codedeploy.deployment_group_name
}

output "codedeploy_deployment_group_arn" {
  value = module.codedeploy.deployment_group_arn
}


output "codebuild_role_arn" {
  value = module.iam.codebuild_role_arn
}

output "codebuild_log_group_name" {
  value = module.monitoring.codebuild_log_group_name
}

output "codebuild_log_group_arn" {
  value = module.monitoring.codebuild_log_group_arn
}

output "codepipeline_role_arn" {
  value = module.iam.codepipeline_role_arn
}

output "alerts_topic_arn" {
  value = module.monitoring.alerts_topic_arn
}

output "deployment_alarm_names" {
  value = module.monitoring.deployment_alarm_names
}

module "pipeline" {
  source = "../../modules/pipeline"

  codebuild_project_name = "releaseguard-build"
  pipeline_name          = "releaseguard-pipeline"

  artifact_bucket_name             = module.storage.artifact_bucket_name
  codebuild_role_arn               = module.iam.codebuild_role_arn
  codepipeline_role_arn            = module.iam.codepipeline_role_arn
  connection_arn                   = var.github_connection_arn
  codedeploy_application_name      = module.codedeploy.application_name
  codedeploy_deployment_group_name = module.codedeploy.deployment_group_name
  codebuild_log_group_name         = module.monitoring.codebuild_log_group_name

  github_repository = "Vibhu2155/releaseguard-uc03"
  github_branch     = "main"
  detect_changes    = false

  artifact_kms_key_arn   = null
  approval_sns_topic_arn = null

  # Provider-level default_tags in providers.tf apply the standard ReleaseGuard tags.
  tags = {}

  depends_on = [
    module.iam,
    module.storage,
    module.monitoring,
    module.codedeploy
  ]
}
