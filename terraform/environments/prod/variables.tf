variable "github_connection_arn" {
  description = "ARN of the existing AVAILABLE CodeConnections connection for GitHub (owned outside Terraform)."
  type        = string
  default     = "arn:aws:codeconnections:ap-south-1:398915901504:connection/201e41ed-e672-470c-9f81-70cd5a036410"

  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:(codeconnections|codestar-connections):[a-z0-9-]+:[0-9]{12}:connection/.+$", var.github_connection_arn))
    error_message = "github_connection_arn must be a valid AWS CodeConnections or legacy CodeStar Connections ARN."
  }
}
