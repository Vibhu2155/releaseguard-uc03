resource "aws_iam_role" "codepipeline" {
  name = "releaseguard-codepipeline-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Principal = {
          Service = "codepipeline.amazonaws.com"
        }

        Action = "sts:AssumeRole"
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

resource "aws_iam_role_policy_attachment" "codepipeline" {
  role       = aws_iam_role.codepipeline.name
  policy_arn = "arn:aws:iam::398915901504:policy/ReleaseGuard-CodePipeline-Service"
}

output "codepipeline_role_arn" {
  value = aws_iam_role.codepipeline.arn
}