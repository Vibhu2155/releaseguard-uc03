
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

variable "target_group_name" {
  type = string
}

variable "deployment_alarm_names" {
  type = list(string)
}

variable "alerts_topic_arn" {
  type = string
}