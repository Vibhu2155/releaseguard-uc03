# ReleaseGuard UC03 — CI/CD pipeline module (`terraform/modules/pipeline`)

Terraform module for **M2.9 (CodeBuild)**, **M2.10 (CodePipeline)** and
**M2.12 (manual production approval)**, plus the CodeDeploy deploy action that
**M2.11** will exercise.

> **Status: applied to AWS and exercised end to end.** The module was validated
> locally (`terraform fmt -check`, `terraform init -backend=false`, `terraform
> validate`, plus the structural checks in [§16](#16-local-validation)), then applied
> to account `398915901504` in `ap-south-1` and used for real releases: build
> `releaseguard-build:88abcb5b-3583-407b-9e78-0cce8ae3c51f`, pipeline execution
> `1807ee24-5b66-4a96-b365-d7b9b40a4bc8`, manual approval granted at
> `ProductionApproval`, and a CodeDeploy blue-green deployment that rolled back
> automatically (`d-0KF5GU17M` → `d-BQR4WRUW9`). The statements below that describe
> the module as unapplied are the pre-apply record; see
> [§15](#15-first-aws-execution-checklist) for the outcomes and
> [`../../../docs/DEMO-EVIDENCE.md`](../../../docs/DEMO-EVIDENCE.md) for the evidence.

Owner: Member 2 (`feature/application-cicd`). The application, `buildspec.yml`,
`appspec.yml` and `deployment/` in this repository are the other half of the
contract; this module only wires them into a pipeline.

---

## 1. Purpose and architecture

The module declares **two** resources and nothing else:

| # | Resource | Why |
| --- | --- | --- |
| 1 | `aws_codebuild_project.this` | Runs the repository's `buildspec.yml`: install, test, `npm audit`, two Trivy scans, artifact packaging. |
| 2 | `aws_codepipeline.this` | The four-stage release pipeline. |

Everything shared is **consumed, never created**:

```
Member 1 owns                          this module owns
------------------------------------   --------------------------------------
S3 artifact bucket (versioned)         CodeBuild project
CodeBuild service role                 CodePipeline pipeline
CodePipeline service role
CloudWatch log group + retention
CodeConnections connection
CodeDeploy application + deployment group
ALB / target groups / ASG / launch template
SNS approval topic (optional)
KMS key (optional)
VPC, subnets, security groups
```

The module creates **no** IAM role, IAM policy, S3 bucket, KMS key, SNS topic,
CodeDeploy application or deployment group, no CloudWatch log group and no
networking. That is enforced by the structural checks in
[§16](#16-local-validation): any such resource type in the module is a defect.

### Pipeline shape

```
        ┌──────────┐   ┌──────────┐   ┌──────────────────────┐   ┌──────────┐
GitHub →│  Source  │──→│  Build   │──→│  ProductionApproval  │──→│  Deploy  │→ EC2
  main  │          │   │          │   │      (manual)        │   │          │  blue/green
        └──────────┘   └──────────┘   └──────────────────────┘   └──────────┘
          SourceArtifact  BuildArtifact      no artifacts           BuildArtifact
          (CODE_ZIP)      (appspec.yml at                            → CodeDeploy
                           the zip root)
```

| Stage | Action name | Category / Owner / Provider / Version | Artifacts | Configuration |
| --- | --- | --- | --- | --- |
| 1 `Source` | `Source` | Source / AWS / `CodeStarSourceConnection` / 1 | out: `SourceArtifact` | `ConnectionArn`, `FullRepositoryId`, `BranchName`, `OutputArtifactFormat=CODE_ZIP`, `DetectChanges` |
| 2 `Build` | `Build` | Build / AWS / `CodeBuild` / 1 | in: `SourceArtifact`, out: `BuildArtifact` | `ProjectName = aws_codebuild_project.this.name` |
| 3 `ProductionApproval` | `ApproveProductionRelease` | Approval / AWS / `Manual` / 1 | none | `CustomData` (always), `NotificationArn` (only when a topic ARN is supplied) |
| 4 `Deploy` | `Deploy` | Deploy / AWS / `CodeDeploy` / 1 | in: `BuildArtifact` | `ApplicationName`, `DeploymentGroupName` |

`pipeline_type = "V1"`: the approved workflow needs no triggers block, no
pipeline variables and no `execution_mode`, which are V2-only features. V1 keeps
the pipeline cost and configuration surface minimal.

---

## 2. CodeBuild project

| Setting | Value | Note |
| --- | --- | --- |
| `name` | `releaseguard-build` (variable) | |
| `source.type` | `CODEPIPELINE` | the source zip arrives from the Source stage |
| `source.buildspec` | `buildspec.yml` | root of the repository |
| `artifacts.type` | `CODEPIPELINE` | the staging directory becomes `BuildArtifact` |
| `environment.type` | `LINUX_CONTAINER` | |
| `environment.image` | `aws/codebuild/standard:7.0` | **Ubuntu-based**, not Amazon Linux 2023 — the build container and the EC2 target are different machines |
| `environment.compute_type` | `BUILD_GENERAL1_SMALL` | 3 GB / 2 vCPU is enough for this build |
| `environment.image_pull_credentials_type` | `CODEBUILD` | AWS-managed credentials; no Docker Hub account, no stored secret |
| `environment.privileged_mode` | `false` | `buildspec.yml` never builds an image |
| `build_timeout` | 20 minutes (variable, 5–480) | |
| `service_role` | `var.codebuild_role_arn` | supplied by Member 1 |
| `vpc_config` | **absent** | AWS-managed networking, see [§7](#7-network-and-egress) |
| `logs_config.cloudwatch_logs` | `ENABLED`, group `var.codebuild_log_group_name` | group owned by Member 1 |
| `encryption_key` | `var.artifact_kms_key_arn` (may be `null`) | CMK for build output artifacts |
| environment variables | **none** | Node.js 22 comes from `runtime-versions` in the buildspec; no credential is passed in |

`buildspec.yml` itself already fails the build unless `node --version` starts with
`v22.`, so a drifted image is caught at the first step rather than producing an
artifact the EC2 runtime cannot run. The module deliberately does **not** install
Node.js — `runtime-versions: nodejs: 22` in the buildspec is the single source of
truth for the toolchain.

---

## 3. Inputs

### Required (no defaults — no fabricated identifiers)

| Name | Type | Description |
| --- | --- | --- |
| `artifact_bucket_name` | `string` | Existing versioned S3 bucket used as the CodePipeline artifact store. |
| `codebuild_role_arn` | `string` | Existing CodeBuild service role ARN. |
| `codepipeline_role_arn` | `string` | Existing CodePipeline service role ARN. |
| `connection_arn` | `string` | Existing CodeConnections (or legacy `codestar-connections`) ARN in state `AVAILABLE`. |
| `codedeploy_application_name` | `string` | Existing CodeDeploy application (EC2/On-Premises). |
| `codedeploy_deployment_group_name` | `string` | Existing production deployment group (blue/green, auto-rollback). |

### Optional (approved defaults)

| Name | Type | Default | Description |
| --- | --- | --- | --- |
| `codebuild_project_name` | `string` | `releaseguard-build` | CodeBuild project name. |
| `pipeline_name` | `string` | `releaseguard-pipeline` | Pipeline name. |
| `github_repository` | `string` | `Vibhu2155/releaseguard-uc03` | `owner/name` the source action reads. |
| `github_branch` | `string` | `main` | Branch the source action tracks. |
| `artifact_kms_key_arn` | `string` / `null` | `null` | Customer-managed KMS key for pipeline and build artifacts. `null` configures no CMK explicitly, so AWS-managed defaults apply (`aws/s3`); not the same as the bucket's SSE-S3 default. |
| `approval_sns_topic_arn` | `string` / `null` | `null` | Existing SNS topic for approval notifications. `null` omits `NotificationArn` entirely. |
| `detect_changes` | `bool` | `false` | Start an execution when the branch changes; CodeConnections detects changes through its GitHub integration, not polling. See [§9](#9-automatic-source-detection). |
| `build_timeout_minutes` | `number` | `20` | CodeBuild timeout, validated to 5–480. |
| `codebuild_log_group_name` | `string` | `/releaseguard/prod/codebuild` | Log group CodeBuild writes to. Provisioned and retained by Member 1. |
| `tags` | `map(string)` | `{}` | Extra tags; Member 1's provider `default_tags` still apply. |

All sixteen approved variables exist and nothing else does. Validation rejects
malformed ARNs, empty required identifiers and out-of-range timeouts at
`terraform validate`/`plan` time, not at apply time.

## 4. Outputs

| Name | Value | Use |
| --- | --- | --- |
| `codebuild_project_name` | `aws_codebuild_project.this.name` | |
| `codebuild_project_arn` | `aws_codebuild_project.this.arn` | IAM scoping, CloudWatch alarms |
| `pipeline_name` | `aws_codepipeline.this.name` | |
| `pipeline_arn` | `aws_codepipeline.this.arn` | IAM scoping, EventBridge rules |
| `codebuild_log_group_name` | `var.codebuild_log_group_name` | log shipping and alarms; Member 1 owns the group |

No credentials, tokens or connection secrets are exposed.

---

## 5. Example root-module invocation

This block is **illustrative only** and is deliberately not written into
Member 1's root configuration. `<...>` marks a value Member 1 must supply; the
`module.networking`-style references show the intended wiring once the other
modules exist.

```hcl
# terraform/environments/prod/main.tf  (Member 1's file - shown, not modified)

module "pipeline" {
  source = "../../modules/pipeline"

  # Existing shared resources, all owned by Member 1.
  artifact_bucket_name             = "<artifact-bucket-name>"
  codebuild_role_arn               = "<codebuild-service-role-arn>"
  codepipeline_role_arn            = "<codepipeline-service-role-arn>"
  connection_arn                   = "<codeconnections-connection-arn>"
  codedeploy_application_name      = "<codedeploy-application-name>"
  codedeploy_deployment_group_name = "<codedeploy-deployment-group-name>"

  # Optional, all off by default.
  # artifact_kms_key_arn   = "<kms-key-arn>"
  # approval_sns_topic_arn = "<sns-topic-arn>"
  # detect_changes         = false

  tags = {
    Owner = "Member2"
  }
}

output "pipeline_arn" {
  value = module.pipeline.pipeline_arn
}
```

Notes:

* The module inherits the caller's provider — region `ap-south-1`,
  `default_tags` and credentials all come from Member 1's `providers.tf`. The
  module contains no `provider` block, no `backend` block and no credentials.
* Do not pass `detect_changes = true` until the pipeline has been proven end to
  end once (see [§10](#10-initial-execution-precautions)).
* `/releaseguard/prod/codebuild` must already exist and be owned by Member 1
  ([§8](#8-cloudwatch-logging-ownership)).

---

## 6. Artifact bucket and encryption contract

The pipeline uses Member 1's existing bucket, received as
`artifact_bucket_name` and never hardcoded:

| Property | Reported state | Owner |
| --- | --- | --- |
| Region | `ap-south-1` | Member 1 |
| Versioning | enabled | Member 1 |
| Default encryption | SSE-S3 (`AES256`) | Member 1 |
| Public access | blocked | Member 1 |
| Object ownership | `BucketOwnerEnforced` | Member 1 |
| Transport | HTTPS-only bucket policy | Member 1 |

**Two different encryption layers — do not conflate them.**

1. **The bucket's default encryption** (SSE-S3) applies to every object written
   into the bucket, including the `SourceArtifact` and `BuildArtifact` zips that
   CodePipeline stores there. It needs no key policy and no KMS permission.
2. **CodePipeline artifact-store encryption** is a property of the *pipeline*,
   not the bucket. With `artifact_kms_key_arn = null` the pipeline does not
   reference any customer-managed key, so AWS-managed encryption defaults apply:
   CodePipeline and CodeBuild normally use the AWS-managed S3 key (`aws/s3`) for
   the artifacts they generate. That is **not** the same as the artifact bucket's
   SSE-S3 default encryption, and it is why "SSE-S3 is enabled" alone is not
   evidence that no KMS permissions are ever involved. When a customer-managed
   key is supplied, this module renders the
   `artifact_store { encryption_key { id, type = "KMS" } }` block **and** sets the
   same key as the CodeBuild project's `encryption_key`, so both halves agree.

   With a CMK in play the CodePipeline and CodeBuild roles need
   `kms:GenerateDataKey*` and `kms:Decrypt` on that key, and the key policy must
   allow both roles. Member 1 must confirm the key policy before enabling this
   input. Actual encryption compatibility and the required IAM/KMS permissions
   must be verified during integration — that includes confirming which key the
   AWS-managed default path actually uses in the target account and region.

The module never creates a KMS key. `null` is the default and references no
customer-managed key at all, so a nonexistent key can never be forced.

---

## 7. Network and egress

The CodeBuild project has **no `vpc_config`**, so the build runs on CodeBuild's
AWS-managed networking, which already has public internet egress. `npm ci`
(`registry.npmjs.org`), the pinned Trivy download (GitHub releases) and Trivy's
database (`ghcr.io`) all work without a NAT gateway, subnet or VPC endpoint.

Two things that are *not* true, recorded because they are easy to assume:

* AWS interface endpoints only expose AWS services. None of them serve
  `registry.npmjs.org`, `github.com` or `ghcr.io`.
* If a VPC is ever attached, putting the project in a "public" subnet does not by
  itself grant internet access: CodeBuild does not assign public IP addresses to
  its VPC ENIs, so a route to an internet gateway is not enough. A NAT gateway or
  an HTTP proxy is required in that case.

---

## 8. CloudWatch logging ownership

`logs_config.cloudwatch_logs` is always `ENABLED`, writing to
`var.codebuild_log_group_name` (default `/releaseguard/prod/codebuild`).

**Member 1 owns that log group**, including its retention policy and any KMS
encryption on it. This module never creates, updates or deletes it: there is no
`aws_cloudwatch_log_group` resource and no "create it yourself" switch, because
two managers of one group would fight over retention. Member 1 must create
`/releaseguard/prod/codebuild` before the first build — if the group does not
exist, CodeBuild creates it implicitly with **no retention set**, and those logs
never expire.

Required permissions on the supplied **CodeBuild service role**
(`codebuild_role_arn`):

```
logs:CreateLogStream
logs:PutLogEvents
```

`logs:CreateLogGroup` is deliberately **not** required: the group pre-exists and
Member 1 provisions it. Add it only if the team later decides to let CodeBuild
create the group implicitly. For a KMS-encrypted group the role also needs
`kms:Encrypt*`/`kms:Decrypt` on that key. This module creates no IAM policy for
any of it.

---

## 9. Automatic source detection

`DetectChanges` is rendered from `var.detect_changes`, defaulting to `false` so
the first integration is deliberate rather than reactive.

* **`false`** — the pipeline does not react to branch changes. Executions happen
  only when started explicitly (console "Release change", or `aws codepipeline
  start-pipeline-execution`).
* **`true`** — CodeConnections notifies CodePipeline of repository changes through
  its GitHub integration (no polling), and an execution starts when `main` moves.

Two cautions:

1. **`DetectChanges = false` does not guarantee that creating the pipeline starts
   no execution.** AWS may start an initial execution when a pipeline is created
   or updated in some conditions, and a manual start is always possible. Treat the
   first apply as a production event: coordinate with Member 1, and rely on the
   `ProductionApproval` stage to stop anything reaching EC2.
2. Enable `detect_changes = true` only **after** the pipeline has completed once
   end to end and the repository owner has approved continuous operation.

No GitHub personal access token, OAuth token or embedded credential is
configured anywhere: the connection holds the authorization.

---

## 10. Initial execution precautions

Before the first `terraform apply` that creates this pipeline:

1. Confirm the CodeConnections connection is `AVAILABLE`
   ([§11](#11-codeconnections-authorization)).
2. Confirm the CodeDeploy application and **production** deployment group exist,
   use EC2/On-Premises, and have auto-rollback enabled.
3. Confirm the artifact bucket exists in `ap-south-1` with versioning on.
4. Confirm both service roles exist and carry the permissions in
   [§13](#13-iam-requirements-member-1-review).
5. Keep `detect_changes = false` for the first apply.
6. Agree who is watching the first execution, and agree that **nobody approves**
   the `ProductionApproval` stage until the build log has been reviewed.

---

## 11. CodeConnections authorization

The connection is created and authorized **outside** this module (console:
Developer Tools → Settings → Connections, or `aws codeconnections`). Procedure:

1. Create a connection of provider type **GitHub** in `ap-south-1`.
2. The repository owner (`Vibhu2155`) opens the pending connection and completes
   the GitHub OAuth handshake, granting access to `Vibhu2155/releaseguard-uc03`
   (install the AWS Connector for GitHub app on that repository only).
3. Wait until the connection status is `AVAILABLE`. A connection in `PENDING` or
   `ERROR` makes every source action fail immediately.
4. Copy the **actual** ARN AWS returned and pass it as `connection_arn`.

ARN namespaces are **not** interchangeable. Older connections use
`arn:aws:codestar-connections:<region>:<account>:connection/<id>`; newer ones use
`arn:aws:codeconnections:<region>:<account>:connection/<id>`. The module accepts
either, passes the value through verbatim, and the CodePipeline role's
`codestar-connections:UseConnection` / `codeconnections:UseConnection` permission
must be scoped to **that exact ARN**.

If authorization is later revoked, the source action fails with an
authorization error and no build starts — the pipeline does not silently deploy
an older revision.

---

## 12. Manual approval behaviour

The `ProductionApproval` stage is **unconditional**: there is no `count`, no
`for_each` and no `dynamic` block around the stage or the action, so no input can
remove it. It takes no input artifacts and produces none.

`CustomData` (always present) asks the approver to confirm five things:

1. **Tests** — the Build stage log shows the full `node:test` suite passing with
   0 failures. Linux CodeBuild runs every test with no skips (the four
   POSIX-signal tests are skipped only on Windows developers' machines).
2. **Security** — `npm audit --audit-level=high` clean, and both Trivy scans
   (vulnerabilities `HIGH,CRITICAL`, committed secrets) exited 0.
3. **Artifact** — `BuildArtifact` belongs to the expected source revision
   (`RELEASE_COMMIT` in the build log) and `appspec.yml` is at the archive root.
4. **Production readiness** — the blue environment is healthy and the target
   group reports healthy targets.
5. **Rollback readiness** — the last known-good revision is identified and
   auto-rollback is enabled on the deployment group.

`NotificationArn` is rendered **only** when `approval_sns_topic_arn` is supplied;
`merge()` omits the key entirely otherwise, so no empty string is sent. The module
never creates a topic.

The approval is time-unbounded: the pipeline waits until someone approves or
rejects. Approving starts the CodeDeploy deployment; rejecting fails the
execution and moves no traffic.

---

## 13. IAM requirements (Member 1 review)

This module creates **no** IAM resource. The permissions below are what the
supplied roles must already carry. Names are illustrative; scope every ARN to the
real resource.

### CodeBuild service role (`codebuild_role_arn`)

| Purpose | Permissions |
| --- | --- |
| Read the source artifact the pipeline wrote | `s3:GetObject`, `s3:GetObjectVersion` on `<artifact-bucket>/*` |
| Write the build artifact back | `s3:PutObject` on `<artifact-bucket>/*` |
| Bucket metadata CodeBuild needs | `s3:GetBucketLocation`, `s3:GetBucketAcl`, `s3:ListBucket` on `<artifact-bucket>` |
| Build logs | `logs:CreateLogStream`, `logs:PutLogEvents` on `<codebuild-log-group>` (Member 1 creates the group, so `logs:CreateLogGroup` is not needed) |
| Encryption, only when a CMK is supplied | `kms:GenerateDataKey*`, `kms:Decrypt` on `<artifact-kms-key>` |

No `s3:DeleteObject`, no bucket-wide wildcard on other buckets, and no
`AdministratorAccess`.

### CodePipeline service role (`codepipeline_role_arn`)

| Purpose | Permissions |
| --- | --- |
| Use the GitHub connection | `codestar-connections:UseConnection` **or** `codeconnections:UseConnection`, scoped to `<connection-arn>` (match the ARN namespace actually returned) |
| Read/write pipeline artifacts | `s3:GetObject`, `s3:PutObject`, `s3:GetObjectVersion`, `s3:ListBucket`, `s3:GetBucketLocation`, `s3:GetBucketVersioning` on `<artifact-bucket>` and `<artifact-bucket>/*` |
| Start builds and read status | `codebuild:StartBuild`, `codebuild:BatchGetBuilds`, `codebuild:StopBuild` (optional) on `<codebuild-project-arn>` |
| Start deployments and read them | `codedeploy:CreateDeployment`, `codedeploy:GetDeployment`, `codedeploy:GetDeploymentConfig`, `codedeploy:GetApplication`, `codedeploy:GetApplicationRevision`, `codedeploy:RegisterApplicationRevision` on `<codedeploy-application>` and the deployment group |
| Approval notifications (only when configured) | `sns:Publish` on `<approval-sns-topic>` |
| Encryption, only when a CMK is supplied | `kms:GenerateDataKey*`, `kms:Decrypt` on `<artifact-kms-key>` |

### Permissions *Member 1* needs to provision this module

These belong to whoever runs `terraform apply`, not to either service role:

* Create the CodeBuild project and the pipeline, and read the resources they
  reference (`codebuild:CreateProject`, `codepipeline:CreatePipeline`, plus the
  usual describe/list calls).
* `iam:PassRole` on **both** service roles, restricted with
  `iam:PassedToService` = `codebuild.amazonaws.com` and
  `codepipeline.amazonaws.com`. Without it, apply fails with "not authorized to
  perform iam:PassRole".
* `logs:CreateLogGroup` / `logs:PutRetentionPolicy` for
  `/releaseguard/prod/codebuild`, which Member 1 owns. The module only references
  the name, so these are Member 1's to apply, not the module's.

---

## 14. Integration and cleanup

**Integration order.** Apply this module *after* the bucket, both roles, the
connection, the CodeDeploy application and the deployment group exist. Terraform
does not model those dependencies because they arrive as strings; if they are
missing, the pipeline is created but the first execution fails.

**State.** The module has no backend and stores no state of its own; it lives in
Member 1's environment state. Nothing here should be planned or applied with a
local backend.

**Teardown.** `terraform destroy` removes the CodeBuild project and the pipeline.
It removes **no** shared resource — not the bucket, the roles, the connection, the
CodeDeploy application, the SNS topic, the KMS key, and **not** the CloudWatch log
group, which Member 1 owns. Build logs and pipeline history in CloudWatch and S3
outlive the pipeline by design.

**Renaming.** Changing `codebuild_project_name` or `pipeline_name` replaces the
resource. CodeBuild replaces in place (same name, new configuration) only when
nothing else changes; renaming creates a new project and deletes the old one, and
the pipeline references the project by name, so a rename is applied as an update
to the pipeline too. Do not rename during a deployment.

---

## 15. First AWS execution checklist

**Outcome.** Every item below has since been observed on the real account across the V2
and V3 releases. The list is kept in its original form because it is the acceptance
criteria that were used, with the observed result recorded beside each item.

Documented acceptance criteria, and what the real runs showed:

| # | Check | Observed result |
| --- | --- | --- |
| 1 | Connection is `AVAILABLE` | Confirmed by Member 1 (`codeconnections get-connection`) |
| 2 | Source stage retrieves the `main` revision | Source stage green; build resolved `b455bcc44c66ec8384cdba7b6aff87ab130e8d3e` |
| 3 | Node.js 22 runtime | `install` phase assertions passed on `standard:7.0` |
| 4 | All Linux tests pass | `# pass 28 / # fail 0 / # skipped 0` |
| 5 | `npm audit` and Trivy clean | `found 0 vulnerabilities`; both Trivy scans exited 0 |
| 6 | `BuildArtifact` produced | 21-file artifact uploaded for the Deploy stage |
| 7 | `appspec.yml` at the artifact root | Verified at source, staging and zip level |
| 8 | Executable hook bits preserved | Hook scripts present and executable in the archive |
| 9 | Manifest matches the source revision | `commitSource: codebuild`, `commit: b455bcc4…` |
| 10 | Approval blocks the deploy | Execution waited at `ProductionApproval` until a person approved it |
| 11 | CodeDeploy integration works | Blue-green deployment ran; replacement fleet registered with `releaseguard-tg`; automatic rollback succeeded |

The pre-apply wording of the checklist follows, unchanged:

| # | Check | Evidence to capture |
| --- | --- | --- |
| 1 | Connection is `AVAILABLE` | `aws codeconnections get-connection` status |
| 2 | Source stage retrieves the `main` revision | Source stage output artifact + `CODEBUILD_RESOLVED_SOURCE_VERSION` |
| 3 | Node.js 22 runtime | `node --version` line in the `install` phase log |
| 4 | All Linux tests pass | `# pass 28 / # fail 0 / # skipped 0` in the `pre_build` log |
| 5 | `npm audit` and Trivy clean | both Trivy invocations exit 0, `npm audit` reports 0 vulnerabilities |
| 6 | `BuildArtifact` produced | artifact listed on the Build stage |
| 7 | `appspec.yml` at the artifact root | unzip the artifact; `appspec.yml` must be top-level, not nested |
| 8 | Executable hook bits preserved | `unzip -Z` on the CodeBuild-generated zip shows `0755` on the five hooks |
| 9 | Manifest matches the source revision | `release-manifest.json` `source.commit` == pipeline source commit |
| 10 | Approval blocks the deploy | the execution waits at `ProductionApproval`; Deploy does not start |
| 11 | CodeDeploy integration works | blue/green deployment reaches the green target group and shifts traffic |

Until items 1–11 have been observed on the real account, this module is
**unproven against AWS**, no matter how clean the local validation is.

---

## 16. Local validation

From the repository root (requires Terraform ≥ 1.10; the AWS provider is
downloaded during `init`):

```bash
terraform fmt -recursive terraform/modules/pipeline
terraform fmt -check -recursive terraform/modules/pipeline
terraform -chdir=terraform/modules/pipeline init -backend=false
terraform -chdir=terraform/modules/pipeline validate
```

Afterwards remove the generated `.terraform/` directory and
`.terraform.lock.hcl` from the module: they are validation by-products, not module
content. (The root `.gitignore` already covers `.terraform/`; the lock file is
not ignored, so delete it rather than committing it.)

`validate` proves syntax, types, variable validation rules and internal
references. It does **not** prove that the bucket, roles, connection, application
or deployment group exist, that the IAM policies are sufficient, or that
CodeDeploy can run the revision. Those need a real account.

### Structural checks

`validate` does not tell you whether the *shape* the review asked for is still
there. These greps are the reproducible form of that review; each one must return
exactly what the comment says:

```bash
cd terraform/modules/pipeline

# Exactly two managed resources, and only these two types.
grep -h '^resource "' *.tf | wc -l              # 2
grep -h '^resource "' *.tf | sort -u            # aws_codebuild_project + aws_codepipeline

# No shared infrastructure declared here.
grep -nE 'resource "(aws_(iam|s3_bucket|kms|sns|codedeploy|vpc|lb|cloudwatch))' *.tf   # no output

# Four stages, in order, and only four.
grep -n 'name *= "\(Source\|Build\|ProductionApproval\|Deploy\)"' main.tf

# Artifact flow: SourceArtifact out of Source into Build; BuildArtifact out of
# Build into Deploy; the approval stage carries no artifacts.
grep -n 'artifacts' main.tf

# CodeBuild: no VPC, no privileged mode, AWS-managed image credentials.
grep -nE 'vpc_config|privileged_mode|image_pull_credentials_type' main.tf

# Pipeline type and the approval gate are explicit.
grep -nE 'pipeline_type|category *= "Approval"' main.tf
```


---

## 17. Known limitations

| Limitation | Consequence |
| --- | --- |
| ~~Never applied to AWS~~ **Applied and exercised** | The original consequence applied to the local-validation phase. The module was subsequently planned and applied by Member 1 and used for the V1, V2 and V3 releases, so provider-side behaviour is confirmed by real executions rather than assumed. |
| ~~No `terraform plan` performed~~ **Planned and applied** | The original consequence applied to the local-only phase; the module has since been planned and applied against account `398915901504`. |
| Cross-resource references are strings | Terraform cannot order this module after Member 1's resources; a missing bucket/role fails at execution, not at plan. |
| No pipeline notifications other than the optional SNS approval | No EventBridge rule, no failure alerting — Member 1's monitoring module owns that. |
| The build log group is not managed here | Member 1 must create `/releaseguard/prod/codebuild` with a retention policy; a group CodeBuild creates implicitly has none. |
| V1 pipeline only | No V2 triggers, variables or `execution_mode`; parallel actions are not modelled. |
| Single region | The module assumes every resource is in the caller's region (`ap-south-1`); no cross-region artifact store or action. |
