# ReleaseGuard — IAM and Artifact Encryption Prerequisites

This document records the externally managed IAM policies, administrator-applied corrections, KMS/S3 encryption context, and verification status required for the production CI/CD pipeline (`terraform/environments/prod` integrating `terraform/modules/pipeline`).

All policies listed here are owned and managed externally by the AWS account administrator (account `398915901504`, region `ap-south-1`). Terraform (`terraform/modules/iam`) creates the IAM service roles and attaches the service policies by ARN; it does **not** declare or modify these managed policy documents.

---

## 1. Externally Managed Pipeline IAM Policies (Ownership & Attachment Targets)

| # | Policy Name & ARN | Owner | Target / Attachment | Role Trust Relationship | Policy JSON Availability |
| --- | --- | --- | --- | --- | --- |
| 1 | `ReleaseGuard-CodeBuild-Service`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-CodeBuild-Service` | Account Admin | Attached to role `releaseguard-codebuild-role` (`AROAVZYJ5TBAA2HNTVPZA`) — verified via `iam:ListAttachedRolePolicies` | `codebuild.amazonaws.com` (`sts:AssumeRole`), conditioned on `aws:SourceAccount = 398915901504` and `aws:SourceArn = arn:aws:codebuild:ap-south-1:398915901504:project/releaseguard-build` | **Available** (corrected document in §2.1) |
| 2 | `ReleaseGuard-CodePipeline-Service`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-CodePipeline-Service` | Account Admin | Attached to role `releaseguard-codepipeline-role` (`AROAVZYJ5TBAC7FNCXOI4`) — verified via `iam:ListAttachedRolePolicies` | `codepipeline.amazonaws.com` (`sts:AssumeRole`) | **Unavailable** (`iam:GetPolicy` / `iam:GetPolicyVersion` returned `AccessDenied` for `releaseguard-member1`; not invented here) |
| 3 | `ReleaseGuard-EC2-ArtifactRead`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-EC2-ArtifactRead` | Account Admin | Attached to role `releaseguard-ec2-role` (`AROAVZYJ5TBADRK33FF7M`, instance profile `releaseguard-ec2-profile`) — verified via `iam:ListAttachedRolePolicies` and `iam:GetInstanceProfile` | `ec2.amazonaws.com` (`sts:AssumeRole`) | **Unavailable** (`iam:GetPolicy` / `iam:GetPolicyVersion` returned `AccessDenied` for `releaseguard-member1`; not invented here) |
| 4 | `ReleaseGuard-Member1-CodeBuildProvisioning`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-Member1-CodeBuildProvisioning` | Account Admin | Member 1 identity (`arn:aws:iam::398915901504:user/releaseguard-member1`). Direct IAM attachment listing (`iam:ListAttachedUserPolicies`, `iam:ListGroupsForUser`, `iam:ListEntitiesForPolicy`) was `AccessDenied`; effective read access (`codebuild:BatchGetProjects`) was verified after admin application | N/A (IAM user/group provisioning policy) | **Available** (corrected document in §2.2) |
| 5 | `ReleaseGuard-Member1-CodePipelineProvisioning`<br>`arn:aws:iam::398915901504:policy/ReleaseGuard-Member1-CodePipelineProvisioning` | Account Admin | Member 1 identity (`arn:aws:iam::398915901504:user/releaseguard-member1`). Direct IAM attachment listing was `AccessDenied`; effective read access (`codepipeline:GetPipeline`, `codeconnections:GetConnection`) was verified after admin application | N/A (IAM user/group provisioning policy) | **Available** (corrected document in §2.3) |

> **Missing policy disclosure:** The JSON documents and default version IDs for `ReleaseGuard-CodePipeline-Service` and `ReleaseGuard-EC2-ArtifactRead` could not be retrieved by `releaseguard-member1` (`iam:GetPolicy`, `iam:GetPolicyVersion`, `iam:ListPolicyVersions`, and `iam:ListEntitiesForPolicy` returned `AccessDenied`). Those two policies must be inspected directly by an AWS administrator before first pipeline execution.

---

## 2. Administrator-Applied Pipeline IAM Policy Corrections

The following three corrected policy documents were prepared locally, validated for JSON syntax and AWS IAM managed-policy size limits (`<= 6,144` characters excluding whitespace), reviewed by the coordinator, and manually applied by the AWS administrator.

### 2.1 `ReleaseGuard-CodeBuild-Service`

- **Change applied:** Preserved `ArtifactBucketAccess`, `ArtifactRead`, and `BuildLogDelivery`; updated `PipelineArtifactWrite` (`s3:PutObject`) to allow both `arn:aws:s3:::releaseguard-artifacts-398915901504/releaseguard-pipeline/*` and the 20-character truncated prefix `arn:aws:s3:::releaseguard-artifacts-398915901504/releaseguard-pipelin/*` while keeping `releases/*` protected from writes.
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

## 3. CloudWatch Monitoring Read-Permission Corrections

- **Initial blocker:** `cloudwatch:ListMetrics`, `cloudwatch:GetMetricStatistics`, `cloudwatch:GetMetricData`, and `cloudwatch:DescribeAlarmHistory` all returned `AccessDenied` for `arn:aws:iam::398915901504:user/releaseguard-member1`.
- **Administrator correction:** Read-only CloudWatch metric and ReleaseGuard alarm history permissions were added to Member 1's existing monitoring policy.
- **Verified post-correction read operations:**
  - `cloudwatch:ListMetrics` (`AWS/ApplicationELB`) — **Succeeded**
  - `cloudwatch:GetMetricData` (`AWS/ApplicationELB` 60s metrics) — **Succeeded**
  - `cloudwatch:GetMetricStatistics` (`AWS/EC2` `StatusCheckFailed*` at 300s native resolution) — **Succeeded**
  - `cloudwatch:DescribeAlarmHistory` (`releaseguard-no-healthy-targets`, `releaseguard-target-5xx`) — **Succeeded**
- **Missing information disclosure:** The exact JSON policy document and policy ARN of Member 1's monitoring policy were not retrieved (`iam:GetPolicy` / `iam:GetPolicyVersion` are not granted to `releaseguard-member1`) and are therefore not reproduced here.

---

## 4. Existing AWS-Managed KMS Key (`aws/s3`) and Artifact Bucket Encryption

### Observed S3 Bucket Configuration (`releaseguard-artifacts-398915901504`)
Verified via `aws s3api` read-only calls:
- **Default encryption:** `SSEAlgorithm = "AES256"` (SSE-S3), `BucketKeyEnabled = false`, `BlockedEncryptionTypes = ["SSE-C"]`
- **Bucket policy (`DenyInsecureTransport`):** Denies `s3:*` on bucket and `/*` when `aws:SecureTransport == "false"`
- **Ownership controls:** `ObjectOwnership = "BucketOwnerEnforced"`
- **Versioning:** `Status = "Enabled"`
- **Public access block:** All four public-access flags `true`

### AWS-Managed KMS Key (`alias/aws/s3`)
- In `terraform/environments/prod/main.tf`, `module "pipeline"` passes `artifact_kms_key_arn = null`. When no customer-managed KMS key is supplied, CodePipeline and CodeBuild use AWS-managed default encryption (`alias/aws/s3`) for pipeline-generated artifacts, which is distinct from the bucket's SSE-S3 default.
- Calling `aws kms describe-key --key-id alias/aws/s3 --region ap-south-1` revealed the underlying key ARN inside the error response:
  `arn:aws:kms:ap-south-1:398915901504:key/dbdfb5e8-ff3f-42c9-b332-191f96fe2f22`
- **Permission blocker / missing metadata:** `kms:DescribeKey`, `kms:ListAliases`, and `kms:GetKeyPolicy` all returned `AccessDeniedException` for `releaseguard-member1` (and `alias/aws/s3` passed directly to `get-key-policy` returns `InvalidArnException: Key Aliases are not supported for this operation`). Per AWS KMS documentation, `alias/aws/s3` is an AWS-managed key whose key policy is controlled by AWS (not customer-editable) and grants usage via `kms:ViaService = s3.ap-south-1.amazonaws.com` to authorized principals in account `398915901504`.
- **Pending check:** Whether `ReleaseGuard-CodeBuild-Service`, `ReleaseGuard-CodePipeline-Service`, and `ReleaseGuard-EC2-ArtifactRead` operate cleanly with the `aws/s3` path (without additional KMS identity permissions) remains to be verified by an administrator inspection and/or during the first live pipeline execution.

---

## 5. Administrator Setup and Verification Procedures

### 5.1 Pre-Integration Read-Only Verification (Member 1)
Run with `--profile releaseguard-tf --region ap-south-1`:

```powershell
# 1. Verify caller identity
aws sts get-caller-identity --profile releaseguard-tf

# 2. Verify CodeBuild read permission (expects empty projects + projectsNotFound prior to apply)
aws codebuild batch-get-projects --names releaseguard-build --profile releaseguard-tf --region ap-south-1

# 3. Verify CodePipeline read permission (expects PipelineNotFoundException rather than AccessDenied prior to apply)
aws codepipeline get-pipeline --name releaseguard-pipeline --profile releaseguard-tf --region ap-south-1

# 4. Verify GitHub CodeConnections status (expects ConnectionStatus: AVAILABLE)
aws codeconnections get-connection `
  --connection-arn arn:aws:codeconnections:ap-south-1:398915901504:connection/201e41ed-e672-470c-9f81-70cd5a036410 `
  --profile releaseguard-tf --region ap-south-1
```

### 5.2 Pending Administrator-Only Verification (Required Before First Pipeline Execution)
An AWS administrator with `iam:GetPolicy`, `iam:GetPolicyVersion`, `iam:ListEntitiesForPolicy`, and `kms:DescribeKey` permissions should confirm:
1. `ReleaseGuard-CodePipeline-Service` includes:
   - `codeconnections:UseConnection` (and `codestar-connections:UseConnection`) scoped to `arn:aws:codeconnections:ap-south-1:398915901504:connection/201e41ed-e672-470c-9f81-70cd5a036410`.
   - S3 read/write/versioning permissions on `releaseguard-artifacts-398915901504` and pipeline artifact prefixes (including truncated prefixes).
   - `codebuild:StartBuild`, `codebuild:BatchGetBuilds` on `arn:aws:codebuild:ap-south-1:398915901504:project/releaseguard-build`.
   - CodeDeploy deployment/application/revision permissions for `releaseguard-app` and `releaseguard-prod`.
2. `ReleaseGuard-EC2-ArtifactRead` allows `s3:GetObject` and `s3:GetObjectVersion` on CodePipeline-generated `BuildArtifact` objects (not only `releases/*`), so CodeDeploy `DownloadBundle` succeeds on EC2 instances.
3. `alias/aws/s3` (`arn:aws:kms:ap-south-1:398915901504:key/dbdfb5e8-ff3f-42c9-b332-191f96fe2f22`) is `Enabled` and compatible with `ReleaseGuard-CodeBuild-Service`, `ReleaseGuard-CodePipeline-Service`, and `ReleaseGuard-EC2-ArtifactRead`.
4. `ReleaseGuard-Member1-CodeBuildProvisioning` and `ReleaseGuard-Member1-CodePipelineProvisioning` are attached to `releaseguard-member1` (or its IAM group).

---

## 6. Verified Read Permissions vs. Untested Provisioning / Runtime Permissions

| Category | Verified by Live AWS CLI Execution | Untested (Pending Checkpoint 3+ / First Execution) |
| --- | --- | --- |
| **Member 1 Read Access** | `sts:GetCallerIdentity`, `codebuild:BatchGetProjects` (`releaseguard-build`), `codepipeline:GetPipeline` (`releaseguard-pipeline`), `codeconnections:GetConnection` (`AVAILABLE`), `cloudwatch:ListMetrics`, `cloudwatch:GetMetricData`, `cloudwatch:GetMetricStatistics`, `cloudwatch:DescribeAlarmHistory`, `cloudwatch:DescribeAlarms`, `iam:GetRole` / `ListAttachedRolePolicies` / `GetInstanceProfile`, `s3api` bucket inspection, `deploy` read operations | `iam:GetPolicy*`, `iam:ListEntitiesForPolicy`, `iam:GetUser`/`ListAttachedUserPolicies`/`ListGroupsForUser`, `kms:DescribeKey`/`GetKeyPolicy`, `ssm:DescribeInstanceInformation`/`DescribeSessions` (all `AccessDenied` for `releaseguard-member1`) |
| **Member 1 Provisioning** | `BatchGetProjects` & `GetPipeline` read calls | `codebuild:CreateProject`, `UpdateProject`, `DeleteProject`; `codepipeline:CreatePipeline`, `UpdatePipeline`, `DeletePipeline`, `TagResource`, `UntagResource`, `ListTagsForResource`; `iam:PassRole`; `codeconnections:PassConnection` / `codestar-connections:PassConnection` |
| **Pipeline & Service Runtime** | Role trust policies & policy attachment names on `releaseguard-codebuild-role`, `releaseguard-codepipeline-role`, `releaseguard-ec2-role`, `releaseguard-codedeploy-role` | Source stage GitHub fetch via `UseConnection`, CodeBuild `s3:GetObject`/`PutObject` & CloudWatch `/releaseguard/prod/codebuild` delivery, `aws/s3` KMS artifact encryption/decryption, CodeDeploy `DownloadBundle` via `ReleaseGuard-EC2-ArtifactRead`, manual approval (`StartPipelineExecution` / `PutApprovalResult` intentionally omitted from Member 1 policies at this checkpoint) |

---

## 7. Remaining S3 Artifact Prefix Uncertainty

- AWS documents that CodePipeline shortens S3 artifact folder names to keep temporary job-worker credential policies within IAM size limits, and AWS examples commonly show truncation at 20 characters (`releaseguard-pipelin` for the 21-character pipeline name `releaseguard-pipeline`).
- **Remaining uncertainty:** AWS documentation does **not** establish a formal API contract guaranteeing an exact 20-character truncation length. `ReleaseGuard-CodeBuild-Service` allows `s3:PutObject` on both `releaseguard-pipeline/*` and `releaseguard-pipelin/*` while keeping `releases/*` write-protected.
- **Required runtime verification:** Inspect the actual S3 key prefix written during the first CodePipeline execution, and confirm that `ReleaseGuard-CodePipeline-Service` and `ReleaseGuard-EC2-ArtifactRead` also cover that exact prefix (including `releaseguard-pipelin/*` if prefix-restricted).
