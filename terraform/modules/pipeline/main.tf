# ReleaseGuard UC03 - CI/CD pipeline module (M2.9 + M2.10 + M2.12).
#
# Declares exactly two resources:
#   1. aws_codebuild_project       - runs buildspec.yml (test, scan, package)
#   2. aws_codepipeline            - Source -> Build -> ProductionApproval -> Deploy
#
# Everything shared - the artifact S3 bucket, both service roles, the
# CodeConnections connection, the CodeDeploy application and deployment group,
# the ALB/ASG/target groups, the CloudWatch build log group, the SNS topic and
# any KMS key - is created by Member 1 and arrives through input variables. This
# module never duplicates them and never creates IAM policies.

locals {
  # Shown to the approver in the CodePipeline console. Kept under the 1024
  # character CustomData limit. It deliberately names no account identifiers.
  approval_custom_data = join("\n", [
    "ReleaseGuard UC03 - production release approval for CampusEvents.",
    "",
    "Confirm ALL of the following before approving:",
    "1. Tests: the Build stage log shows the full node:test suite passing with 0 failures (Linux CodeBuild runs every test, no skips).",
    "2. Security: npm audit --audit-level=high reported no high/critical vulnerabilities, and both Trivy scans (vulnerabilities HIGH/CRITICAL, committed secrets) exited 0.",
    "3. Artifact: BuildArtifact belongs to the expected source revision (RELEASE_COMMIT in the build log) and appspec.yml sits at the archive root, not nested.",
    "4. Production readiness: the current blue environment is healthy, the target group reports healthy targets, and the deployment window is agreed.",
    "5. Rollback readiness: the last known-good revision is identified and auto-rollback is enabled on the deployment group.",
    "",
    "Approving starts a CodeDeploy blue/green deployment that moves production traffic. Rejecting stops the pipeline and moves no traffic.",
  ])

  # NotificationArn is omitted entirely when no topic is supplied, rather than
  # sent as an empty string.
  approval_configuration = merge(
    { CustomData = local.approval_custom_data },
    var.approval_sns_topic_arn == null ? {} : { NotificationArn = var.approval_sns_topic_arn },
  )
}

# ---------------------------------------------------------------------------
# CodeBuild project (M2.9)
# ---------------------------------------------------------------------------
# Source and artifacts are both CODEPIPELINE: CodePipeline hands the source zip
# to the build and receives the BuildArtifact output. There is no VPC config, so
# the build runs on CodeBuild's AWS-managed networking with public internet
# egress - which is what npm ci (registry.npmjs.org) and the pinned Trivy
# download (GitHub releases, ghcr.io) require. Privileged mode stays off because
# buildspec.yml never builds a container image.
resource "aws_codebuild_project" "this" {
  name          = var.codebuild_project_name
  description   = "ReleaseGuard UC03 - CampusEvents build: tests, npm audit, Trivy scans, CodeDeploy artifact packaging."
  service_role  = var.codebuild_role_arn
  build_timeout = var.build_timeout_minutes

  # Customer-managed key for build output artifacts. null means no
  # customer-managed key is configured explicitly, so AWS-managed encryption
  # defaults apply: CodePipeline and CodeBuild normally use the AWS-managed S3
  # key (aws/s3). That is NOT the same thing as the artifact bucket's SSE-S3
  # default encryption. Actual encryption compatibility and the required
  # IAM/KMS permissions must be verified during integration.
  encryption_key = var.artifact_kms_key_arn

  artifacts {
    type = "CODEPIPELINE"
  }

  environment {
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = "aws/codebuild/standard:7.0"
    type         = "LINUX_CONTAINER"

    # AWS-managed image credentials: no Docker Hub account, no stored secret.
    image_pull_credentials_type = "CODEBUILD"

    # No Docker build in buildspec.yml.
    privileged_mode = false
  }

  source {
    type      = "CODEPIPELINE"
    buildspec = "buildspec.yml"
  }

  # Member 1 owns /releaseguard/prod/codebuild, including its retention policy:
  # this module only references the name and never creates or manages the group.
  logs_config {
    cloudwatch_logs {
      group_name  = var.codebuild_log_group_name
      status      = "ENABLED"
      stream_name = var.codebuild_project_name
    }
  }

  tags = var.tags
}

# ---------------------------------------------------------------------------
# CodePipeline (M2.10) + manual production approval (M2.12)
# ---------------------------------------------------------------------------
# pipeline_type = "V1" keeps this to the approved four-stage workflow: no
# triggers block, no variables, no execution_mode, all of which are V2-only
# features this use case does not need.
resource "aws_codepipeline" "this" {
  name          = var.pipeline_name
  role_arn      = var.codepipeline_role_arn
  pipeline_type = "V1"

  artifact_store {
    location = var.artifact_bucket_name
    type     = "S3"

    # Only rendered when a key is supplied. CodePipeline-generated artifacts are
    # encrypted by the pipeline itself, independently of the bucket's SSE-S3
    # default, so the KMS choice lives here and in the CodeBuild project above.
    dynamic "encryption_key" {
      for_each = var.artifact_kms_key_arn == null ? [] : [var.artifact_kms_key_arn]

      content {
        id   = encryption_key.value
        type = "KMS"
      }
    }
  }

  # --- Stage 1: Source ------------------------------------------------------
  # CodeStarSourceConnection is the current provider name for CodeConnections.
  # No token, OAuth secret or PAT is configured here: the connection holds the
  # authorization, and the repository owner grants it in the AWS console.
  stage {
    name = "Source"

    action {
      name             = "Source"
      category         = "Source"
      owner            = "AWS"
      provider         = "CodeStarSourceConnection"
      version          = "1"
      output_artifacts = ["SourceArtifact"]

      configuration = {
        ConnectionArn        = var.connection_arn
        FullRepositoryId     = var.github_repository
        BranchName           = var.github_branch
        OutputArtifactFormat = "CODE_ZIP"
        DetectChanges        = var.detect_changes ? "true" : "false"
      }
    }
  }

  # --- Stage 2: Build -------------------------------------------------------
  # ProjectName references the project above, so Terraform creates the project
  # before the pipeline and a rename can never leave the pipeline pointing at a
  # stale name.
  stage {
    name = "Build"

    action {
      name             = "Build"
      category         = "Build"
      owner            = "AWS"
      provider         = "CodeBuild"
      version          = "1"
      input_artifacts  = ["SourceArtifact"]
      output_artifacts = ["BuildArtifact"]

      configuration = {
        ProjectName = aws_codebuild_project.this.name
      }
    }
  }

  # --- Stage 3: ProductionApproval -----------------------------------------
  # Unconditional and always present: there is no count, no for_each and no
  # dynamic block around this stage or action, so no input can remove the gate
  # between Build and Deploy. It takes no input artifacts and produces none.
  stage {
    name = "ProductionApproval"

    action {
      name          = "ApproveProductionRelease"
      category      = "Approval"
      owner         = "AWS"
      provider      = "Manual"
      version       = "1"
      configuration = local.approval_configuration
    }
  }

  # --- Stage 4: Deploy ------------------------------------------------------
  # EC2/On-Premises CodeDeploy blue/green, driven by the deployment group Member
  # 1 owns. No ECS or Lambda substitute, and no output artifact.
  stage {
    name = "Deploy"

    action {
      name            = "Deploy"
      category        = "Deploy"
      owner           = "AWS"
      provider        = "CodeDeploy"
      version         = "1"
      input_artifacts = ["BuildArtifact"]

      configuration = {
        ApplicationName     = var.codedeploy_application_name
        DeploymentGroupName = var.codedeploy_deployment_group_name
      }
    }
  }

  tags = var.tags
}
