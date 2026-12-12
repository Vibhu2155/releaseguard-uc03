output "codebuild_project_name" {
  description = "Name of the CodeBuild project integrated into the production pipeline."
  value       = module.pipeline.codebuild_project_name
}

output "codebuild_project_arn" {
  description = "ARN of the CodeBuild project integrated into the production pipeline."
  value       = module.pipeline.codebuild_project_arn
}

output "pipeline_name" {
  description = "Name of the production CodePipeline."
  value       = module.pipeline.pipeline_name
}

output "pipeline_arn" {
  description = "ARN of the production CodePipeline."
  value       = module.pipeline.pipeline_arn
}
