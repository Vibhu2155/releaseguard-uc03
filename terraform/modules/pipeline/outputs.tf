# Outputs of the ReleaseGuard UC03 pipeline module.
#
# Names and ARNs only - no credentials, tokens or connection secrets. These are
# what Member 1's root module needs to wire up log shipping, alarms and IAM
# policy scoping.

output "codebuild_project_name" {
  description = "Name of the CodeBuild project that runs buildspec.yml."
  value       = aws_codebuild_project.this.name
}

output "codebuild_project_arn" {
  description = "ARN of the CodeBuild project, for scoping IAM and CloudWatch alarms."
  value       = aws_codebuild_project.this.arn
}

output "pipeline_name" {
  description = "Name of the CodePipeline pipeline."
  value       = aws_codepipeline.this.name
}

output "pipeline_arn" {
  description = "ARN of the CodePipeline pipeline, for scoping IAM and EventBridge rules."
  value       = aws_codepipeline.this.arn
}

output "codebuild_log_group_name" {
  description = "CloudWatch Logs group CodeBuild writes build logs to. Member 1 provisions and retains this group; the value is echoed here so the root module can wire log shipping and alarms without repeating the name."
  value       = var.codebuild_log_group_name
}
