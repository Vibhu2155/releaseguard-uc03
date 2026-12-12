
variable "application_name" {
  type    = string
  default = "releaseguard-app"
}

variable "deployment_group_name" {
  type    = string
  default = "releaseguard-prod"
}

variable "service_role_arn" {
  type = string
}

variable "autoscaling_group_name" {
  type = string
}
