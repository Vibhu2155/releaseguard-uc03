
resource "aws_iam_role" "codebuild" {
  name = "releaseguard-codebuild-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Principal = {
          Service = "codebuild.amazonaws.com"
        }

        Action = "sts:AssumeRole"

        Condition = {
          StringEquals = {
            "aws:SourceAccount" = "398915901504"
            "aws:SourceArn"     = "arn:aws:codebuild:ap-south-1:398915901504:project/releaseguard-build"
          }
        }
      }
    ]
  })

  tags = {
    Project     = "ReleaseGuard"
    Course      = "IT317E"
    UseCase     = "UC03"
    Environment = "prod"
    ManagedBy   = "Terraform"
    Owner       = "Member1"
  }
}

resource "aws_iam_role_policy_attachment" "codebuild" {
  role       = aws_iam_role.codebuild.name
  policy_arn = "arn:aws:iam::398915901504:policy/ReleaseGuard-CodeBuild-Service"
}

output "codebuild_role_arn" {
  value = aws_iam_role.codebuild.arn
}
