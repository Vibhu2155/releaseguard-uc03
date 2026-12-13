
variable "project_name" {
  description = "Project name for resource naming"
  type        = string
  default     = "releaseguard"
}

variable "vpc_id" {
  description = "VPC ID from networking module"
  type        = string
}

variable "app_port" {
  description = "Application listening port"
  type        = number
  default     = 8080
}
