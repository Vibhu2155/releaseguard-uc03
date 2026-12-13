
output "ec2_role_arn" {
  description = "EC2 service role ARN"
  value       = aws_iam_role.ec2.arn
}

output "ec2_instance_profile_name" {
  description = "Instance profile used by the Launch Template"
  value       = aws_iam_instance_profile.ec2.name
}

output "ec2_instance_profile_arn" {
  description = "EC2 instance profile ARN"
  value       = aws_iam_instance_profile.ec2.arn
}

output "codedeploy_role_arn" {
  description = "CodeDeploy service role ARN"
  value       = aws_iam_role.codedeploy.arn

  depends_on = [
    aws_iam_role_policy_attachment.codedeploy_base,
    aws_iam_role_policy_attachment.codedeploy_launch_template
  ]
}
