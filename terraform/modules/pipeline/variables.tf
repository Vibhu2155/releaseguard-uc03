# Inputs for the ReleaseGuard UC03 pipeline module (CodeBuild + CodePipeline).
#
# Nothing here carries a fabricated AWS identifier. Values that name a real
# account resource (bucket, role ARNs, connection, CodeDeploy application and
# deployment group) are REQUIRED and have no default, so the module cannot be
# applied against identifiers that do not exist.

# ---------------------------------------------------------------------------
# Names
# ---------------------------------------------------------------------------

variable "codebuild_project_name" {
  description = "Name of the CodeBuild project that runs buildspec.yml. Defaults to the approved ReleaseGuard name."
  type        = string
  default     = "releaseguard-build"

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{1,254}$", var.codebuild_project_name))
    error_message = "codebuild_project_name must be 2-255 characters of letters, digits, hyphens or underscores, starting with a letter or digit."
  }
}

variable "pipeline_name" {
  description = "Name of the CodePipeline pipeline. Defaults to the approved ReleaseGuard name."
  type        = string
  default     = "releaseguard-pipeline"

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$", var.pipeline_name))
    error_message = "pipeline_name must be 1-100 characters of letters, digits, dots, hyphens or underscores, starting with a letter or digit."
  }
}

# ---------------------------------------------------------------------------
# Existing shared resources supplied by Member 1 (never created here)
# ---------------------------------------------------------------------------

variable "artifact_bucket_name" {
  description = "Name of the existing, versioned S3 bucket CodePipeline uses as its artifact store. Created by Member 1; this module never creates a bucket."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.artifact_bucket_name))
    error_message = "artifact_bucket_name must be a valid S3 bucket name (3-63 characters, lowercase letters, digits, dots and hyphens)."
  }
}

variable "codebuild_role_arn" {
  description = "ARN of the existing IAM role CodeBuild assumes. This module creates no IAM role or policy."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:iam::[0-9]{12}:role/.+$", var.codebuild_role_arn))
    error_message = "codebuild_role_arn must be an IAM role ARN (arn:aws:iam::<account-id>:role/<name>)."
  }
}

variable "codepipeline_role_arn" {
  description = "ARN of the existing IAM role CodePipeline assumes. This module creates no IAM role or policy."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:iam::[0-9]{12}:role/.+$", var.codepipeline_role_arn))
    error_message = "codepipeline_role_arn must be an IAM role ARN (arn:aws:iam::<account-id>:role/<name>)."
  }
}

variable "connection_arn" {
  description = "ARN of the existing CodeConnections (formerly CodeStar Connections) connection to GitHub, in the state AVAILABLE. The module consumes it and never creates or authorizes it."
  type        = string

  # Both service namespaces are accepted because AWS returns whichever one the
  # account actually has: `codestar-connections` for connections created before
  # the rename, `codeconnections` for newer ones. The value is passed through
  # verbatim, so the ARN AWS returned is the ARN the pipeline and the IAM policy
  # must use - they are not interchangeable.
  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:(codeconnections|codestar-connections):[a-z0-9-]+:[0-9]{12}:connection/.+$", var.connection_arn))
    error_message = "connection_arn must be a CodeConnections ARN (arn:aws:codeconnections:<region>:<account-id>:connection/<id>) or its legacy codestar-connections equivalent."
  }
}

variable "codedeploy_application_name" {
  description = "Name of the existing CodeDeploy application (EC2/On-Premises) to deploy to. Created and owned by Member 1."
  type        = string

  validation {
    condition     = length(trimspace(var.codedeploy_application_name)) > 0
    error_message = "codedeploy_application_name must not be empty."
  }
}

variable "codedeploy_deployment_group_name" {
  description = "Name of the existing production CodeDeploy deployment group (blue/green with auto-rollback). Created and owned by Member 1; this module never modifies it."
  type        = string

  validation {
    condition     = length(trimspace(var.codedeploy_deployment_group_name)) > 0
    error_message = "codedeploy_deployment_group_name must not be empty."
  }
}

# ---------------------------------------------------------------------------
# Source configuration
# ---------------------------------------------------------------------------

variable "github_repository" {
  description = "GitHub repository in owner/name form that the source action reads."
  type        = string
  default     = "Vibhu2155/releaseguard-uc03"

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9._-]+$", var.github_repository))
    error_message = "github_repository must be in owner/name form, for example Vibhu2155/releaseguard-uc03."
  }
}

variable "github_branch" {
  description = "Branch the source action tracks. Production deployments come from main."
  type        = string
  default     = "main"

  validation {
    condition     = length(trimspace(var.github_branch)) > 0
    error_message = "github_branch must not be empty."
  }
}

variable "detect_changes" {
  description = "Whether the source action starts a pipeline execution when the branch changes. CodeConnections detects repository changes through its GitHub integration rather than polling. Defaults to false so the first integration is controlled: the manual approval stage still gates every deployment."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------------------
# Encryption
# ---------------------------------------------------------------------------

variable "artifact_kms_key_arn" {
  description = "Optional ARN of an existing customer-managed KMS key for pipeline and build artifacts. When null (default) no customer-managed key is configured explicitly, so AWS-managed encryption defaults apply: CodePipeline and CodeBuild normally use the AWS-managed S3 key (aws/s3). That must not be confused with the artifact bucket's SSE-S3 default encryption. When set, the key is applied to the CodePipeline artifact store and the CodeBuild project consistently. Actual encryption compatibility and the required IAM/KMS permissions must be verified during integration."
  type        = string
  default     = null

  validation {
    condition     = var.artifact_kms_key_arn == null || can(regex("^arn:aws[a-zA-Z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.artifact_kms_key_arn))
    error_message = "artifact_kms_key_arn must be null or a KMS key ARN (arn:aws:kms:<region>:<account-id>:key/<id>)."
  }
}

# ---------------------------------------------------------------------------
# Approval notification
# ---------------------------------------------------------------------------

variable "approval_sns_topic_arn" {
  description = "Optional ARN of an existing SNS topic that receives production approval notifications. When null (default) the approval action carries no NotificationArn at all. The module never creates a topic."
  type        = string
  default     = null

  validation {
    condition     = var.approval_sns_topic_arn == null || can(regex("^arn:aws[a-zA-Z-]*:sns:[a-z0-9-]+:[0-9]{12}:.+$", var.approval_sns_topic_arn))
    error_message = "approval_sns_topic_arn must be null or an SNS topic ARN (arn:aws:sns:<region>:<account-id>:<topic-name>)."
  }
}

# ---------------------------------------------------------------------------
# Build runtime
# ---------------------------------------------------------------------------

variable "build_timeout_minutes" {
  description = "CodeBuild build timeout in minutes. The default 20 minutes covers install + test + audit + two Trivy scans + packaging with headroom."
  type        = number
  default     = 20

  validation {
    condition     = var.build_timeout_minutes >= 5 && var.build_timeout_minutes <= 480
    error_message = "build_timeout_minutes must be between 5 and 480 (the CodeBuild allowed range)."
  }
}

# ---------------------------------------------------------------------------
# CloudWatch logging ownership
# ---------------------------------------------------------------------------

variable "codebuild_log_group_name" {
  description = "CloudWatch Logs group CodeBuild writes build logs to. Member 1 provisions and retains this group; the module only references its name."
  type        = string
  default     = "/releaseguard/prod/codebuild"

  validation {
    condition     = can(regex("^[.\\-_/#A-Za-z0-9]{1,512}$", var.codebuild_log_group_name))
    error_message = "codebuild_log_group_name must be 1-512 characters of letters, digits and . - _ / # (a valid CloudWatch Logs group name)."
  }
}

# ---------------------------------------------------------------------------
# Tagging
# ---------------------------------------------------------------------------

variable "tags" {
  description = "Additional tags applied to every resource this module creates. Member 1's provider-level default_tags still apply on top of these."
  type        = map(string)
  default     = {}
}
