
resource "aws_cloudwatch_log_group" "codebuild" {
  name              = "/releaseguard/prod/codebuild"
  retention_in_days = 7

  tags = {
    Project     = "ReleaseGuard"
    Course      = "IT317E"
    UseCase     = "UC03"
    Environment = "prod"
    ManagedBy   = "Terraform"
    Owner       = "Member1"
  }
}

output "codebuild_log_group_name" {
  value = aws_cloudwatch_log_group.codebuild.name
}

output "codebuild_log_group_arn" {
  value = aws_cloudwatch_log_group.codebuild.arn
}
