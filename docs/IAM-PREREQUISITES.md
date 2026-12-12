# ReleaseGuard — IAM and Artifact Encryption Prerequisites

This document records the externally managed IAM policies, administrator-applied corrections, administrator inspection findings, AWS-managed KMS (`aws/s3`) configuration, and verification boundaries for the production CI/CD pipeline (`terraform/environments/prod` integrating `terraform/modules/pipeline`).

All policies listed here are owned and managed externally by the AWS account administrator (account `398915901504`, region `ap-south-1`). Terraform (`terraform/modules/iam`) creates the IAM service roles and attaches the service policies by ARN; it does **not** declare or modify these managed policy documents.

---

## 1. Externally Managed Pipeline IAM Policies (Ownership, Attachments & Status)

| # | Policy Name & ARN | Owner | Attachment Target & Role Trust | Inspection & JSON Status |
| --- | --- | --- | --- | --- |
| 1 | `ReleaseGuard-CodeBuild-Service`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-CodeBuild-Service` | Account Admin | Attached to `releaseguard-codebuild-role` (`AROAVZYJ5TBAA2HNTVPZA`). Trust: `codebuild.amazonaws.com` (`sts:AssumeRole`) with `aws:SourceAccount = 398915901504` and `aws:SourceArn = arn:aws:codebuild:ap-south-1:398915901504:project/releaseguard-build`. | Corrected & administrator-applied; complete JSON in §2.1. Runtime execution untested. |
| 2 | `ReleaseGuard-CodePipeline-Service`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-CodePipeline-Service` | Account Admin | Attached to `releaseguard-codepipeline-role` (`AROAVZYJ5TBAC7FNCXOI4`). Trust: `codepipeline.amazonaws.com` (`sts:AssumeRole`). | **Administrator inspection complete** (§3.1); full JSON not stored locally (`iam:GetPolicy*` denied to `releaseguard-member1`). Runtime execution untested. |
| 3 | `ReleaseGuard-EC2-ArtifactRead`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-EC2-ArtifactRead` | Account Admin | Attached to `releaseguard-ec2-role` (`AROAVZYJ5TBADRK33FF7M`, instance profile `releaseguard-ec2-profile`). Trust: `ec2.amazonaws.com` (`sts:AssumeRole`). | **Administrator inspection complete** (§3.2); full JSON not stored locally (`iam:GetPolicy*` denied to `releaseguard-member1`). Pipeline `BuildArtifact` download untested. |
| 4 | `ReleaseGuard-Member1-CodeBuildProvisioning`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-Member1-CodeBuildProvisioning` | Account Admin | Member 1 (`arn:aws:iam::398915901504:user/releaseguard-member1`). Direct IAM user/group attachment listing is `AccessDenied` to Member 1; effective `codebuild:BatchGetProjects` read access verified. | Corrected & administrator-applied; complete JSON in §2.2. Provisioning mutations untested. |
| 5 | `ReleaseGuard-Member1-CodePipelineProvisioning`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-Member1-CodePipelineProvisioning` | Account Admin | Member 1 (`arn:aws:iam::398915901504:user/releaseguard-member1`). Direct IAM user/group attachment listing is `AccessDenied` to Member 1; effective `codepipeline:GetPipeline` and `codeconnections:GetConnection` read access verified. | Corrected & administrator-applied; complete JSON in §2.3. Provisioning mutations untested. |

---

## 2. Administrator-Applied Pipeline IAM Policy Corrections (Complete JSONs)

The following three corrected policy documents were prepared locally, validated for JSON syntax and AWS IAM managed-policy size limits (`<= 6,144` characters excluding whitespace), reviewed by the coordinator, and manually applied by the AWS administrator.

### 2.1 `ReleaseGuard-CodeBuild-Service`

- **Change applied:** Preserved `ArtifactBucketAccess`, `ArtifactRead`, and `BuildLogDelivery`; updated `PipelineArtifactWrite` (`s3:PutObject`) to allow both `arn:aws:s3:::releaseguard-artifacts-398915901504/releaseguard-pipeline/*` and `arn:aws:s3:::releaseguard-artifacts-398915901504/releaseguard-pipelin/*` while keeping `releases/*` protected from writes.
- **Size check:** `828` characters excluding whitespace (`PASS`, limit `6,144`).

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "ArtifactBucketAccess",
            "Effect": "Allow",
            "Action": [
                "s3:GetBucketLocation",
                "s3:GetBucketAcl",
                "s3:GetBucketVersioning",
                "s3:ListBucket"
            ],
            "Resource": "arn:aws:s3:::releaseguard-artifacts-398915901504"
        },
        {
            "Sid": "ArtifactRead",
            "Effect": "Allow",
            "Action": [
                "s3:GetObject",
                "s3:GetObjectVersion"
            ],
            "Resource": "arn:aws:s3:::releaseguard-artifacts-398915901504/*"
        },
        {
            "Sid": "PipelineArtifactWrite",
            "Effect": "Allow",
            "Action": "s3:PutObject",
            "Resource": [
                "arn:aws:s3:::releaseguard-artifacts-398915901504/releaseguard-pipeline/*",
                "arn:aws:s3:::releaseguard-artifacts-398915901504/releaseguard-pipelin/*"
            ]
        },
        {
            "Sid": "BuildLogDelivery",
            "Effect": "Allow",
            "Action": [
                "logs:CreateLogStream",
                "logs:PutLogEvents"
            ],
            "Resource": "arn:aws:logs:ap-south-1:398915901504:log-group:/releaseguard/prod/codebuild:log-stream:*"
        }
    ]
}
```

### 2.2 `ReleaseGuard-Member1-CodeBuildProvisioning`

- **Change applied:** Preserved all five existing statements (`ManageCodeBuildRole`, `AttachApprovedCodeBuildPolicy`, `PassCodeBuildRole`, `ManageCodeBuildLogGroup`, `DiscoverLogGroups`); appended `ManageReleaseGuardCodeBuildProject` scoped to `arn:aws:codebuild:ap-south-1:398915901504:project/releaseguard-build`.
- **Size check:** `1,783` characters excluding whitespace (`PASS`, limit `6,144`).

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "ManageCodeBuildRole",
            "Effect": "Allow",
            "Action": [
                "iam:CreateRole",
                "iam:GetRole",
                "iam:DeleteRole",
                "iam:UpdateAssumeRolePolicy",
                "iam:TagRole",
                "iam:UntagRole",
                "iam:ListRoleTags",
                "iam:ListRolePolicies",
                "iam:ListAttachedRolePolicies",
                "iam:ListInstanceProfilesForRole"
            ],
            "Resource": "arn:aws:iam::398915901504:role/releaseguard-codebuild-role"
        },
        {
            "Sid": "AttachApprovedCodeBuildPolicy",
            "Effect": "Allow",
            "Action": [
                "iam:AttachRolePolicy",
                "iam:DetachRolePolicy"
            ],
            "Resource": "arn:aws:iam::398915901504:role/releaseguard-codebuild-role",
            "Condition": {
                "ArnEquals": {
                    "iam:PolicyARN": "arn:aws:iam::398915901504:policy/ReleaseGuard-CodeBuild-Service"
                }
            }
        },
        {
            "Sid": "PassCodeBuildRole",
            "Effect": "Allow",
            "Action": "iam:PassRole",
            "Resource": "arn:aws:iam::398915901504:role/releaseguard-codebuild-role",
            "Condition": {
                "StringEquals": {
                    "iam:PassedToService": "codebuild.amazonaws.com"
                }
            }
        },
        {
            "Sid": "ManageCodeBuildLogGroup",
            "Effect": "Allow",
            "Action": [
                "logs:CreateLogGroup",
                "logs:DeleteLogGroup",
                "logs:PutRetentionPolicy",
                "logs:DeleteRetentionPolicy",
                "logs:TagResource",
                "logs:UntagResource",
                "logs:ListTagsForResource",
                "logs:TagLogGroup",
                "logs:UntagLogGroup",
                "logs:ListTagsLogGroup"
            ],
            "Resource": [
                "arn:aws:logs:ap-south-1:398915901504:log-group:/releaseguard/prod/codebuild",
                "arn:aws:logs:ap-south-1:398915901504:log-group:/releaseguard/prod/codebuild:*"
            ]
        },
        {
            "Sid": "DiscoverLogGroups",
            "Effect": "Allow",
            "Action": "logs:DescribeLogGroups",
            "Resource": "*",
            "Condition": {
                "StringEquals": {
                    "aws:RequestedRegion": "ap-south-1"
                }
            }
        },
        {
            "Sid": "ManageReleaseGuardCodeBuildProject",
            "Effect": "Allow",
            "Action": [
                "codebuild:CreateProject",
                "codebuild:UpdateProject",
                "codebuild:DeleteProject",
                "codebuild:BatchGetProjects"
            ],
            "Resource": "arn:aws:codebuild:ap-south-1:398915901504:project/releaseguard-build"
        }
    ]
}
```

### 2.3 `ReleaseGuard-Member1-CodePipelineProvisioning`

- **Change applied:** Preserved all three existing statements (`ManageCodePipelineRole`, `AttachApprovedPipelinePolicy`, `PassCodePipelineRole`); appended `ManageReleaseGuardPipeline`, `PassReleaseGuardGitHubConnection`, and `ReadReleaseGuardGitHubConnection` scoped to `releaseguard-pipeline` and connection `201e41ed-e672-470c-9f81-70cd5a036410`. `codepipeline:StartPipelineExecution` and `codepipeline:PutApprovalResult` were intentionally omitted at this checkpoint.
- **Size check:** `1,874` characters excluding whitespace (`PASS`, limit `6,144`).

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "ManageCodePipelineRole",
            "Effect": "Allow",
            "Action": [
                "iam:CreateRole",
                "iam:GetRole",
                "iam:DeleteRole",
                "iam:UpdateAssumeRolePolicy",
                "iam:TagRole",
                "iam:UntagRole",
                "iam:ListRoleTags",
                "iam:ListRolePolicies",
                "iam:ListAttachedRolePolicies",
                "iam:ListInstanceProfilesForRole"
            ],
            "Resource": "arn:aws:iam::398915901504:role/releaseguard-codepipeline-role"
        },
        {
            "Sid": "AttachApprovedPipelinePolicy",
            "Effect": "Allow",
            "Action": [
                "iam:AttachRolePolicy",
                "iam:DetachRolePolicy"
            ],
            "Resource": "arn:aws:iam::398915901504:role/releaseguard-codepipeline-role",
            "Condition": {
                "ArnEquals": {
                    "iam:PolicyARN": "arn:aws:iam::398915901504:policy/ReleaseGuard-CodePipeline-Service"
                }
            }
        },
        {
            "Sid": "PassCodePipelineRole",
            "Effect": "Allow",
            "Action": "iam:PassRole",
            "Resource": "arn:aws:iam::398915901504:role/releaseguard-codepipeline-role",
            "Condition": {
                "StringEquals": {
                    "iam:PassedToService": "codepipeline.amazonaws.com"
                }
            }
        },
        {
            "Sid": "ManageReleaseGuardPipeline",
            "Effect": "Allow",
            "Action": [
                "codepipeline:CreatePipeline",
                "codepipeline:UpdatePipeline",
                "codepipeline:DeletePipeline",
                "codepipeline:GetPipeline",
                "codepipeline:GetPipelineState",
                "codepipeline:GetPipelineExecution",
                "codepipeline:ListPipelineExecutions",
                "codepipeline:ListActionExecutions",
                "codepipeline:ListTagsForResource",
                "codepipeline:TagResource",
                "codepipeline:UntagResource"
            ],
            "Resource": "arn:aws:codepipeline:ap-south-1:398915901504:releaseguard-pipeline"
        },
        {
            "Sid": "PassReleaseGuardGitHubConnection",
            "Effect": "Allow",
            "Action": [
                "codeconnections:PassConnection",
                "codestar-connections:PassConnection"
            ],
            "Resource": "arn:aws:codeconnections:ap-south-1:398915901504:connection/201e41ed-e672-470c-9f81-70cd5a036410"
        },
        {
            "Sid": "ReadReleaseGuardGitHubConnection",
            "Effect": "Allow",
            "Action": "codeconnections:GetConnection",
            "Resource": "arn:aws:codeconnections:ap-south-1:398915901504:connection/201e41ed-e672-470c-9f81-70cd5a036410"
        }
    ]
}
```

---

## 3. Administrator-Inspected Service Policies

The AWS administrator directly inspected the following two service policies and supplied their policy JSONs to the coordinator. Full JSON documents are not stored locally in this repository and are not reproduced or invented here.

### 3.1 `ReleaseGuard-CodePipeline-Service` (Administrator Inspection Complete)
Verified policy capabilities:
- S3 bucket location, versioning, ACL, and listing access on `releaseguard-artifacts-398915901504`.
- S3 object access across the artifact bucket (`releaseguard-artifacts-398915901504/*`).
- Explicit deny of `s3:PutObject`, `s3:PutObjectAcl`, and `s3:PutObjectTagging` under `releases/*`.
- `UseConnection` for both `codeconnections` and legacy `codestar-connections` action prefixes, scoped to `arn:aws:codeconnections:ap-south-1:398915901504:connection/201e41ed-e672-470c-9f81-70cd5a036410`.
- CodeBuild `StartBuild` and `BatchGetBuilds` scoped to `releaseguard-build`.
- CodeDeploy application, revision, deployment group, and deployment-related permissions.
- **Status:** Administrator inspection complete; actual runtime authorization remains untested until first pipeline execution.

### 3.2 `ReleaseGuard-EC2-ArtifactRead` (Administrator Inspection Complete)
Verified policy capabilities:
- `s3:GetObject` and `s3:GetObjectVersion` on artifact bucket objects using `bucket/*` (not restricted to `releases/*`).
- Access to the regional CodeDeploy installer bucket.
- `s3:ListBucket` and `s3:GetBucketLocation` on the required buckets.
- **Status:** Administrator inspection complete; actual pipeline-generated `BuildArtifact` download on EC2 remains untested until first pipeline deployment.

---

## 4. `ReleaseGuard-Member1-Monitoring` Read-Permission Corrections

The administrator updated `ReleaseGuard-Member1-Monitoring` with read-only CloudWatch metric and ReleaseGuard alarm history permissions by adding the two statements below (the remaining statements of the full monitoring policy JSON are not stored locally and are not invented here):

```json
{
    "Sid": "ReadCloudWatchMetricsMumbai",
    "Effect": "Allow",
    "Action": [
        "cloudwatch:GetMetricStatistics",
        "cloudwatch:GetMetricData",
        "cloudwatch:ListMetrics"
    ],
    "Resource": "*",
    "Condition": {
        "StringEquals": {
            "aws:RequestedRegion": "ap-south-1"
        }
    }
}
```

```json
{
    "Sid": "ReadReleaseGuardAlarmHistory",
    "Effect": "Allow",
    "Action": "cloudwatch:DescribeAlarmHistory",
    "Resource": "arn:aws:cloudwatch:ap-south-1:398915901504:alarm:releaseguard-*"
}
```

All four CloudWatch read operations (`cloudwatch:ListMetrics`, `cloudwatch:GetMetricData`, `cloudwatch:GetMetricStatistics`, and `cloudwatch:DescribeAlarmHistory` on `releaseguard-no-healthy-targets` and `releaseguard-target-5xx`) were subsequently verified successfully via AWS CLI.

---

## 5. Existing AWS-Managed KMS Key (`aws/s3`) & Artifact Bucket Configuration

### Artifact Bucket (`releaseguard-artifacts-398915901504`)
Verified via `aws s3api`:
- **Default encryption:** `SSEAlgorithm = "AES256"` (SSE-S3), `BucketKeyEnabled = false`, `BlockedEncryptionTypes = ["SSE-C"]`
- **Bucket policy (`DenyInsecureTransport`):** Denies `s3:*` on bucket and `/*` when `aws:SecureTransport == "false"`
- **Ownership controls:** `ObjectOwnership = "BucketOwnerEnforced"`
- **Versioning:** `Status = "Enabled"`
- **Public access block:** All four public-access flags `true`

### AWS-Managed KMS Key (`alias/aws/s3`) — Administrator Inspection Complete
In `terraform/environments/prod/main.tf`, `module "pipeline"` retains `artifact_kms_key_arn = null`, so CodePipeline and CodeBuild use AWS-managed default encryption (`alias/aws/s3`). Administrator direct inspection of the key metadata and key policy confirmed:
- **Alias:** `aws/s3` (`alias/aws/s3`)
- **Key ID / ARN:** `dbdfb5e8-ff3f-42c9-b332-191f96fe2f22` (`arn:aws:kms:ap-south-1:398915901504:key/dbdfb5e8-ff3f-42c9-b332-191f96fe2f22`)
- **Status:** `Enabled`
- **Key manager:** `AWS`
- **Verified cryptographic actions:** `kms:Encrypt`, `kms:Decrypt`, `kms:ReEncrypt*`, `kms:GenerateDataKey*`, `kms:DescribeKey`
- **Verified key policy conditions:** `kms:ViaService = s3.ap-south-1.amazonaws.com` and `kms:CallerAccount = 398915901504`
- **Runtime note:** Administrator inspection is complete. No additional KMS permissions are recommended unless justified by actual runtime evidence during first pipeline execution.

---

## 6. Verification Procedures & Permission Boundaries

### 6.1 Member 1 Read-Only Verification Commands (All Verified Passing)
Executed with `--profile releaseguard-tf --region ap-south-1`:

```powershell
aws sts get-caller-identity --profile releaseguard-tf
aws codebuild batch-get-projects --names releaseguard-build --profile releaseguard-tf --region ap-south-1
aws codepipeline get-pipeline --name releaseguard-pipeline --profile releaseguard-tf --region ap-south-1
aws codeconnections get-connection `
  --connection-arn arn:aws:codeconnections:ap-south-1:398915901504:connection/201e41ed-e672-470c-9f81-70cd5a036410 `
  --profile releaseguard-tf --region ap-south-1
```

### 6.2 Boundary Summary

| Category | Status | Scope / Details |
| --- | --- | --- |
| **Administrator-confirmed inspections** | **Complete** | `ReleaseGuard-CodeBuild-Service`, `ReleaseGuard-CodePipeline-Service`, `ReleaseGuard-EC2-ArtifactRead`, `ReleaseGuard-Member1-CodeBuildProvisioning`, `ReleaseGuard-Member1-CodePipelineProvisioning`, `ReleaseGuard-Member1-Monitoring`, and KMS key `alias/aws/s3` (`dbdfb5e8-ff3f-42c9-b332-191f96fe2f22`). |
| **Member 1 CLI access restrictions** | **Restricted (expected least privilege)** | `iam:GetPolicy`, `iam:GetPolicyVersion`, `iam:ListPolicyVersions`, `iam:ListEntitiesForPolicy`, `iam:GetUser`, `iam:ListAttachedUserPolicies`, `iam:ListUserPolicies`, `iam:ListGroupsForUser`, `kms:DescribeKey`, `kms:ListAliases`, `kms:GetKeyPolicy`, and `ssm:Describe*` return `AccessDenied` for `releaseguard-member1`. |
| **Unverified direct user/group attachment listing** | **Unverified via IAM API** | Member 1 cannot list its own attached user or group policies via IAM CLI; effective attachment of the updated provisioning and monitoring policies was confirmed empirically by executing the allowed read APIs. |
| **Verified effective read permissions** | **Verified** | `sts:GetCallerIdentity`, `codebuild:BatchGetProjects` (`releaseguard-build`), `codepipeline:GetPipeline` (`releaseguard-pipeline`), `codeconnections:GetConnection` (`AVAILABLE`), `cloudwatch:ListMetrics`, `GetMetricData`, `GetMetricStatistics`, `DescribeAlarmHistory`, `DescribeAlarms`, `iam:GetRole`/`ListAttachedRolePolicies`/`GetInstanceProfile`, `s3api` bucket inspection, and `deploy` read APIs. |
| **Untested provisioning permissions** | **Untested** | `codebuild:CreateProject`/`UpdateProject`/`DeleteProject`, `codepipeline:CreatePipeline`/`UpdatePipeline`/`DeletePipeline`/`TagResource`/`UntagResource`, `iam:PassRole`, and `codeconnections:PassConnection`/`codestar-connections:PassConnection` (exercised during Checkpoint 3 `terraform plan`/`apply`). |
| **Untested runtime permissions** | **Untested** | Source GitHub fetch via `UseConnection`, CodeBuild S3 artifact read/write & CloudWatch `/releaseguard/prod/codebuild` delivery, `aws/s3` runtime artifact encryption/decryption, CodeDeploy `DownloadBundle` via `ReleaseGuard-EC2-ArtifactRead`, and manual approval (`StartPipelineExecution`/`PutApprovalResult` intentionally omitted from Member 1 policies at this checkpoint). |

---

## 7. Remaining S3 Artifact Prefix Uncertainty

- AWS documents that CodePipeline truncates S3 artifact folder names to keep generated job-worker temporary credential policies within IAM size limits, and AWS examples commonly show 20-character truncation (`releaseguard-pipelin` for the 21-character pipeline name `releaseguard-pipeline`).
- **Remaining uncertainty:** AWS documentation does **not** establish an exact 20-character truncation length as a guaranteed API contract. `ReleaseGuard-CodeBuild-Service` restricts `s3:PutObject` to `releaseguard-pipeline/*` and `releaseguard-pipelin/*` while keeping `releases/*` protected.
- **Note on service/EC2 read policies:** Administrator inspection confirmed `ReleaseGuard-CodePipeline-Service` and `ReleaseGuard-EC2-ArtifactRead` grant object access via `bucket/*` (with explicit write deny on `releases/*` in CodePipeline), so prefix truncation does not restrict those two policies.
- **Runtime observation required:** Confirm the exact S3 object prefix written by CodePipeline and CodeBuild during the first live pipeline execution.
