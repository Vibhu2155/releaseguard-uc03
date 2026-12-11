
variable "project_name" {
  type    = string
  default = "releaseguard"
}

variable "ami_id" {
  description = "Verified Amazon Linux 2023 x86_64 AMI"
  type        = string
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "ec2_security_group_id" {
  type = string
}

variable "instance_profile_name" {
  type = string
}
