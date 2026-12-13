# ReleaseGuard UC03

**A blue-green CI/CD pipeline for a production web application on AWS — provisioned with Terraform,
gated by automated tests and security scans, released only through a manual production approval, and
protected by CodeDeploy automatic rollback.**

ReleaseGuard deploys **CampusEvents**, a small stateless Node.js web application, to an EC2 Auto
Scaling fleet behind an Application Load Balancer. Every change travels the same path: GitHub →
CodePipeline → CodeBuild (tests, dependency audit, Trivy scans, AppSpec validation, artifact
packaging) → manual approval → CodeDeploy blue-green. A deliberately failing revision was used to
prove that a post-traffic failure triggers an **automatic rollback** to the last known-good release,
and that production was restored to V2.0.0 without manual intervention.

![ReleaseGuard UC03 AWS architecture](docs/images/aws-architecture.png)

*The deployed AWS architecture — four-stage CodePipeline, blue-green CodeDeploy on a single shared
target group, and the automatic rollback path. Generated from the Terraform in this repository;
source and regeneration steps are in [docs/diagrams/](docs/diagrams/) and the full detail is in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).*

| Item | Value |
| --- | --- |
| Course / use case | IT317E — UC03, Blue-Green CI/CD Pipeline for a Production Web App |
| Region | `ap-south-1` (Mumbai) |
| Repository | `Vibhu2155/releaseguard-uc03` |
| Live production | <http://releaseguard-alb-1318781330.ap-south-1.elb.amazonaws.com> |
| Running release (verified) | `2.0.0` — `/health` 200, `/version` `{"version":"2.0.0"}`, `/` 200 at 2026-12-13T15:59Z |
| Repository `main` | Contains the **intentional V3 demonstration failure** (3.0.0). Live production runs the previously deployed V2.0.0 — see [Production state](#production-state) |

---

## Contents

1. [Problem statement](#1-problem-statement)
2. [Project objectives](#2-project-objectives)
3. [CampusEvents demonstration application](#3-campusevents-demonstration-application)
4. [Key features and technical achievements](#4-key-features-and-technical-achievements)
5. [Technology stack](#5-technology-stack)
6. [AWS services and their responsibilities](#6-aws-services-and-their-responsibilities)
7. [Architecture overview](#7-architecture-overview)
8. [Complete CI/CD workflow](#8-complete-cicd-workflow)
9. [DevSecOps security gates](#9-devsecops-security-gates)
10. [Blue-green deployment strategy](#10-blue-green-deployment-strategy)
11. [Automatic rollback mechanism](#11-automatic-rollback-mechanism)
12. [Actual deployment results](#12-actual-deployment-results)
13. [Repository directory structure](#13-repository-directory-structure)
14. [Local application setup](#14-local-application-setup)
15. [Faculty demonstration](#15-faculty-demonstration)
16. [Team contributions](#16-team-contributions)
17. [Cost management and resource cleanup](#17-cost-management-and-resource-cleanup)
18. [Known limitations and future scope](#18-known-limitations-and-future-scope)
19. [Detailed documentation](#19-detailed-documentation)

---

## 1. Problem statement

Releasing a web application to EC2 by hand is fragile and unauditable. A typical manual release is:
copy files onto a server, restart the service, and hope. This creates four concrete problems:

| Problem | Consequence |
| --- | --- |
| No automated verification before release | A broken build, a failing test or a vulnerable dependency reaches production exactly like a good one. |
| No release gate | Nobody is forced to review what is about to go live, and there is no record of who allowed it. |
| In-place deployment | Replacing code on the serving instance means the instance must stop serving while it is updated. |
| No reliable recovery path | When a release fails, recovery depends on an engineer remembering what was deployed before, and doing it fast enough. |

ReleaseGuard addresses all four with a single automated, auditable release path.

## 2. Project objectives

1. **Provision the whole environment as code** — VPC, subnets, load balancer, compute, IAM, monitoring,
   pipeline and deployment group — so the environment is reproducible and reviewable.
2. **Automate the release path end to end** — a push to `main` triggers the pipeline; no manual file
   copying and no manual build step.
3. **Block bad releases before they exist** — automated tests, a dependency audit, two Trivy scans and
   structural AppSpec validation must all pass before an artifact is produced.
4. **Require an explicit human approval** before any production deployment.
5. **Deploy without taking the application down** using CodeDeploy blue-green traffic control on a
   single shared target group.
6. **Prove that a failed release recovers automatically** — a deliberate post-traffic failure must
   produce a CodeDeploy-initiated rollback back to the known-good revision.
7. **Measure what users actually observed** during each deployment rather than asserting availability.

## 3. CampusEvents demonstration application

CampusEvents is a college event-discovery portal: a server-rendered dashboard with category filters,
event details and a small read-only JSON API. It is deliberately small, stateless and dependency-light
— which is what makes it a clean subject for a deployment demonstration.

| Endpoint | Purpose | Contract |
| --- | --- | --- |
| `GET /` | Event dashboard | `200 text/html` |
| `GET /health` | Liveness probe used by the ALB target group and CodeDeploy hooks | `200 {"status":"healthy"}` |
| `GET /version` | Release metadata read from `application/package.json` | `200 {"version":"2.0.0","application":"CampusEvents"}` |
| `GET /api/events` | Event collection, optional `?category=` filter | `200 {"count":…,"events":[…],"categories":[…]}` |
| `GET /api/events/:id` | Single event by id | `200 {"event":{…}}`, `404` when unknown |

Why it suits blue-green: it holds **no server-side session and no instance-local state**, so any
instance can answer any request. `/health` is answered from memory and never calls another service,
so a target-group health check can never hang on a dependency.

Release history: **1.0.0** (baseline) → **2.0.0** (release banner, restyled event cards, additional
tests) → **3.0.0** (2.0.0 plus the intentional `AfterAllowTraffic` failure used for the rollback
demonstration).

## 4. Key features and technical achievements

- **Four-stage pipeline with an unconditional manual gate.** `Source → Build → ProductionApproval →
  Deploy`. The approval stage carries no `count`, `for_each` or `dynamic` block, so no configuration
  can remove it.
- **Nine build gates that fail closed.** 28 application tests, `npm audit --audit-level=high`, a Trivy
  vulnerability scan, a Trivy secret scan, a 23-case AppSpec regression suite and three artifact
  verifications. There is no `|| true` and no skipped scan anywhere in `buildspec.yml`.
- **One shared target group, not two.** Blue and green instances register with the **same**
  `releaseguard-tg`; CodeDeploy owns the register/deregister sequence. This is what the Terraform
  actually configures (`load_balancer_info { target_group_info { … } }`).
- **Temporary green fleet.** The replacement fleet is created per deployment
  (`COPY_AUTO_SCALING_GROUP`) and does not exist between deployments. On success the original fleet is
  terminated after a 10-minute wait; on rollback the replacement fleet is removed.
- **A demonstrated automatic rollback.** Deployment `d-0KF5GU17M` failed in `AfterAllowTraffic` and
  CodeDeploy created rollback deployment `d-BQR4WRUW9` (creator `codeDeployRollback`, status
  `Succeeded`, ~2 min 22 s), restoring production to `2.0.0`.
- **A version-stamped, verifiable artifact.** `release-manifest.json` records the application version,
  the resolved source commit, the commit source and the runtime contract; the pipeline exports those
  values back out of the artifact instead of recomputing them.
- **Second-by-second availability evidence.** A monitoring tool records `/health` and `/version`
  probes to CSV across each deployment window, so the observed release transition and any failed probe
  are documented rather than assumed.
- **Infrastructure as code with remote, locked, encrypted state**, and least-privilege IAM roles for
  each AWS service rather than a shared administrator role.

## 5. Technology stack

| Layer | Technology | Used for |
| --- | --- | --- |
| Application | Node.js 22, Express 4, Helmet | CampusEvents HTTP server and security headers |
| Tests | `node --test`, Supertest | 28 automated tests, including process-lifecycle tests |
| Infrastructure | Terraform ≥ 1.10, AWS provider 6.75.0 | All AWS resources, remote S3 state with locking |
| CI/CD | AWS CodePipeline, CodeBuild, CodeDeploy, CodeConnections | Build, approval and blue-green deployment |
| Build image | `aws/codebuild/standard:7.0` (Ubuntu-based) | Node.js 22 + Python 3.11 toolchain |
| Security scanning | Trivy 0.77.0 (checksum-verified), `npm audit` | Dependency vulnerabilities and committed secrets |
| Runtime | Amazon Linux 2023, systemd, `t3.micro` | Application instances |
| Monitoring | Amazon CloudWatch (logs, metric alarms), Amazon SNS | Log retention, deployment alarms, notifications |
| Measurement | Python 3 (`scripts/measure_availability.py`) | Continuous availability sampling to CSV |
| VCS / review | Git, GitHub pull requests | Branch review before merge to `main` |

## 6. AWS services and their responsibilities

| Service | Resource in this project | Responsibility |
| --- | --- | --- |
| AWS CodeConnections | connection `201e41ed-…` (GitHub) | Authorises CodePipeline to read the repository; the webhook that starts an execution on a push to `main`. |
| AWS CodePipeline | `releaseguard-pipeline` | Orchestrates the four stages and stores `SourceArtifact`/`BuildArtifact`. |
| AWS CodeBuild | `releaseguard-build` | Runs `buildspec.yml`: installs the toolchain, runs tests and scans, packages and verifies the artifact. |
| Amazon S3 | `releaseguard-artifacts-398915901504` | Versioned artifact store for pipeline artifacts; SSE (AES256), public access blocked, HTTPS-only bucket policy. |
| AWS KMS | AWS-managed key `alias/aws/s3` | Encrypts artifacts at rest. **No customer-managed key is provisioned** — `artifact_kms_key_arn = null`. |
| AWS CodeDeploy | application `releaseguard-app`, group `releaseguard-prod` | Executes the blue-green deployment: provisions the replacement fleet, runs lifecycle hooks, shifts traffic, rolls back on failure. |
| AWS IAM | `releaseguard-codepipeline-role`, `releaseguard-codebuild-role`, `releaseguard-codedeploy-role`, `releaseguard-ec2-role` + instance profile | One least-privilege role per service; the instance profile carries artifact-read, CloudWatch Logs and SSM access. |
| Amazon VPC | `vpc-03be7975118202508` (10.0.0.0/16) | Isolated network for the ALB and application instances. |
| Internet Gateway | `igw-0c9f8c0da77acd3b9` | Inbound HTTP from users and outbound HTTPS for package installation. No NAT gateway is used. |
| Amazon EC2 Auto Scaling | `releaseguard-blue-asg` (2/2/2), plus the temporary replacement ASG | Keeps the application fleet at the desired capacity; the fleet is CodeDeploy-owned after handover. |
| Elastic Load Balancing | `releaseguard-alb`, target group `releaseguard-tg` | Public HTTP entry point; health-checks `/health`; forwards to whichever fleet is registered. |
| Amazon CloudWatch | `/releaseguard/prod/application`, `/releaseguard/prod/codebuild`, alarms `releaseguard-no-healthy-targets`, `releaseguard-target-5xx` | Log retention (7 days) and the two deployment guardrail alarms. |
| Amazon SNS | `releaseguard-alerts` | Receives CloudWatch alarm state changes and CodeDeploy deployment events (`DeploymentStart`, `Success`, `Failure`, `Stop`, `Rollback`). |
| AWS Systems Manager | `amazon-ssm-agent` on each instance | Administrative access without SSH (SSH is not opened). |

## 7. Architecture overview

The full diagram — every resource, all four flow types and the deployment lifecycle — is in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). This is the compact view:

```mermaid
flowchart LR
    DEV["Developer<br/>push to main"] --> REPO["GitHub repository<br/>Vibhu2155/releaseguard-uc03"]
    REPO --> CONN["AWS CodeConnections"]
    CONN --> PIPE["AWS CodePipeline<br/>Source → Build → ProductionApproval → Deploy"]
    PIPE --> BUILD["AWS CodeBuild<br/>releaseguard-build"]
    BUILD -.->|"BuildArtifact"| S3[("Amazon S3 artifact store<br/>versioned · SSE AES256")]
    PIPE --> APPROVE{"Manual production<br/>approval"}
    APPROVE --> DEPLOY["AWS CodeDeploy<br/>releaseguard-app / releaseguard-prod"]
    S3 -.->|"revision"| DEPLOY
    DEPLOY --> TG["Target group releaseguard-tg<br/>HTTP :8080 · health check /health"]

    subgraph NET["VPC vpc-03be7975118202508 · 10.0.0.0/16 · ap-south-1"]
        ALB["Application Load Balancer releaseguard-alb<br/>HTTP :80"]
        TG
        BLUE["Blue fleet — serving release<br/>releaseguard-blue-asg · 2 instances"]
        GREEN["Green fleet — temporary<br/>created per deployment only"]
    end

    USERS["End users"] -->|"HTTP"| ALB
    ALB --> TG
    TG --> BLUE
    TG -.->|"registered only during a deployment"| GREEN
```

**Flow conventions used throughout this repository's diagrams**

| Line style | Meaning |
| --- | --- |
| Solid arrow `-->` | CI/CD control flow or an operational action |
| Thick arrow `==>` | Build artifact flow |
| Dotted arrow `-.->` | Terraform provisioning, resource reference, or a conditional/transient path |
| Labelled `HTTP` arrow | Real end-user traffic |

## 8. Complete CI/CD workflow

| Stage | Action | What actually happens | Output |
| --- | --- | --- | --- |
| 1. Source | `Source` (CodeStarSourceConnection) | CodeConnections fetches the `main` branch as `CODE_ZIP` (no `.git` history) when the branch moves. | `SourceArtifact` |
| 2. Build | `Build` (CodeBuild) | Installs Node.js 22 / Python 3.11 / Trivy, runs every gate, packages the allowlisted artifact, verifies it at source, staging and zip level. | `BuildArtifact` |
| 3. ProductionApproval | `ApproveProductionRelease` (Manual) | Waits indefinitely for a human. The `CustomData` prompt requires the approver to confirm tests, security scans, artifact identity, production readiness and rollback readiness. | none |
| 4. Deploy | `Deploy` (CodeDeploy) | Starts a blue-green deployment: provisions the replacement fleet, runs the lifecycle hooks, shifts traffic, and rolls back automatically if the deployment fails. | — |

Automatic triggering is **enabled** (`detect_changes = true`), so a merge to `main` starts an
execution immediately. Approval is what prevents an unreviewed build from reaching production.
The gate-by-gate diagram, including every failure path, is in
[docs/ARCHITECTURE.md § 2](docs/ARCHITECTURE.md#2-cicd-workflow-and-failure-paths).

## 9. DevSecOps security gates

Every gate below runs inside CodeBuild and is **fail-closed**: a non-zero exit stops the build, no
artifact is uploaded, and the Deploy stage is never reached.

| # | Gate | Command / tool | Blocks the release when |
| --- | --- | --- | --- |
| 1 | Toolchain pinning | `node --version`, `python3 --version` assertions | The image does not provide Node.js 22.x or Python 3.11.x |
| 2 | Dependency install | `npm ci` | The lockfile and `package.json` disagree, or the registry is unreachable |
| 3 | Application tests | `npm test` (`node --test` + Supertest) | Any of the 28 tests fails |
| 4 | Dependency audit | `npm audit --audit-level=high` | A high or critical advisory exists |
| 5 | Vulnerability scan | `trivy fs --scanners vuln --severity HIGH,CRITICAL --exit-code 1` | A HIGH/CRITICAL dependency vulnerability is found |
| 6 | Secret scan | `trivy fs --scanners secret --exit-code 1` | A credential-like string is committed |
| 7 | AppSpec schema + hook validation | `deployment/scripts/verify_artifact.sh` | `appspec.yml` is structurally invalid, a hook path is absolute, a script fails `bash -n`, or a file has CRLF endings |
| 8 | AppSpec regression suite | `deployment/ci/test_appspec_validation.sh` | Any of the 23 negative/positive cases does not behave as expected |
| 9 | Artifact integrity | `package_artifact.sh` + `verify_artifact.sh --staging` | The inventory is wrong, a hook is not executable, a prohibited file is present, or the manifest disagrees with `package.json` |

Gates 7 and 8 exist because of a real defect: deployment `d-207QKN66M` failed in `BeforeInstall`
because `permissions[].type` was written as a YAML scalar (`type: file`) instead of a sequence. That
document is valid YAML and invalid to CodeDeploy, so the pipeline now validates it against the
CodeDeploy schema before an artifact can be produced.

## 10. Blue-green deployment strategy

The deployment group is configured as:

```hcl
deployment_style {
  deployment_type   = "BLUE_GREEN"
  deployment_option = "WITH_TRAFFIC_CONTROL"
}

blue_green_deployment_config {
  green_fleet_provisioning_option { action = "COPY_AUTO_SCALING_GROUP" }
  deployment_ready_option         { action_on_timeout = "CONTINUE_DEPLOYMENT" }
  terminate_blue_instances_on_deployment_success {
    action                           = "TERMINATE"
    termination_wait_time_in_minutes = 10
  }
}

load_balancer_info { target_group_info { name = "releaseguard-tg" } }
```

What that means in practice:

1. **One target group.** Blue and green instances register with the same `releaseguard-tg`. There is
   no second target group and no listener swap; CodeDeploy moves registration, the ALB keeps
   forwarding to the same target group.
2. **The green fleet is temporary.** CodeDeploy copies the Auto Scaling group configuration and
   launches replacement instances. Between deployments there is exactly one fleet.
3. **Traffic moves per instance.** The deployment configuration is `CodeDeployDefault.OneAtATime`, so
   the original instance is deregistered (`BlockTraffic`) and the replacement is registered
   (`AllowTraffic`) one instance at a time. The target group's `deregistration_delay` is 30 s.
4. **The original fleet is retired only after success**, 10 minutes after the deployment succeeds.
5. **ASG ownership sits with CodeDeploy.** Terraform provisioned the initial fleet, then handed the
   replaceable fleet over with a `removed { … destroy = false }` block and
   `ignore_changes = [autoscaling_groups]` on the deployment group, so Terraform cannot revert a
   CodeDeploy-managed association. See [docs/ASG-OWNERSHIP.md](docs/ASG-OWNERSHIP.md).

## 11. Automatic rollback mechanism

Rollback is a CodeDeploy feature, not application code. The deployment group enables it explicitly:

```hcl
auto_rollback_configuration {
  enabled = true
  events  = ["DEPLOYMENT_FAILURE", "DEPLOYMENT_STOP_ON_ALARM"]
}
```

- **`DEPLOYMENT_FAILURE`** — any lifecycle hook exits non-zero, or the deployment fails for a service
  reason.
- **`DEPLOYMENT_STOP_ON_ALARM`** — either `releaseguard-no-healthy-targets` or
  `releaseguard-target-5xx` enters `ALARM` during the deployment (`alarm_configuration` is enabled with
  `ignore_poll_alarm_failure = false`).

**Where the failure happens decides whether a rollback occurs.** This distinction is the core of the
demonstration, and the two V3 attempts are documented separately because of it:

| Failure point | Traffic state | CodeDeploy result |
| --- | --- | --- |
| `ValidateService` (runs before target-group registration) | Nothing shifted | Deployment fails, but no traffic moved. CodeDeploy reports that automatic rollback was **not needed** and no rollback deployment is created. This is **pre-traffic containment**, not a rollback. |
| `AfterAllowTraffic` (runs after registration) | Replacement instance is receiving traffic | Deployment fails and CodeDeploy creates a **rollback deployment** to the previous revision. |

The rollback restores the previous revision's files, service and registration; the ALB target group
returns to the previously healthy fleet. Observed on `d-0KF5GU17M` → `d-BQR4WRUW9`.

## 12. Actual deployment results

| # | Deployment | Release | Outcome |
| --- | --- | --- | --- |
| 1 | `d-1KZ8HYGW9` | 1.0.0 | **Succeeded** — first blue-green release, V1 serving traffic |
| 2 | `d-TWOC5SX6M` | 2.0.0 | **Succeeded** — traffic moved from V1 to V2 under continuous monitoring |
| 3 | `d-8UDPWNZ6M` | 3.0.0 | **Failed in `ValidateService`** — deliberate failure *before* traffic rerouting. No rollback deployment was required; the failure was contained pre-traffic. |
| 4 | `d-0KF5GU17M` | 3.0.0 | **Failed in `AfterAllowTraffic`** — deliberate post-traffic failure. `ValidateService` and `AllowTraffic` both succeeded first. |
| 5 | `d-BQR4WRUW9` | 2.0.0 | **Succeeded** — automatic rollback created by CodeDeploy (`codeDeployRollback`), ~2 min 22 s, production restored to V2.0.0 |

Pipeline executions: `12148604-4c98-49a9-a8e3-9470ebc62377` (V2) and
`1807ee24-5b66-4a96-b365-d7b9b40a4bc8` (corrected V3). Build
`releaseguard-build:88abcb5b-3583-407b-9e78-0cce8ae3c51f` produced the corrected V3 artifact from
merge commit `b455bcc44c66ec8384cdba7b6aff87ab130e8d3e` (PR #7).

Deployment IDs, console links, gate results and the availability measurement for each window are in
**[docs/DEMO-EVIDENCE.md](docs/DEMO-EVIDENCE.md)**.

### Production state

- **Live production runs CampusEvents 2.0.0.** Verified at 2026-12-13T15:59:47Z: `/health` → `200`,
  `/version` → `{"version":"2.0.0","application":"CampusEvents"}`, `/` → `200`.
- **Repository `main` contains the intentional V3 demonstration failure** (`application/package.json`
  is `3.0.0`, and `deployment/scripts/after_allow_traffic.sh` fails for 3.0.0 by design). The code in
  `main` is therefore *not* the code running in production; production runs V2.0.0, which was deployed
  before the demonstration failure was merged.
- The failed replacement fleet from the rollback was removed under Master Review #39, so no unused V3
  instances remain.

## 13. Repository directory structure

```text
releaseguard-uc03/
├── README.md                     This overview
├── buildspec.yml                 CodeBuild: toolchain, tests, scans, packaging, verification
├── appspec.yml                   CodeDeploy: file mappings, permissions, lifecycle hooks
├── application/                  CampusEvents (Node.js 22, Express, no build step)
│   ├── src/                      app.js, server.js, logger.js, data/events.js
│   ├── public/                   index.html, styles.css, app.js, SVG assets
│   ├── tests/                    Application tests + process-lifecycle tests (28 total)
│   └── README.md                 Application contract and test inventory
├── deployment/
│   ├── scripts/                  Lifecycle hooks (stop, before_install, install, start,
│   │                             validate, after_allow_traffic) + packaging/verification tools
│   ├── systemd/                  releaseguard.service
│   ├── ci/                       Trivy installer, AppSpec validator, regression suite, hook harness
│   └── README.md                 Deployment contract and hook reference
├── scripts/
│   ├── measure_availability.py   Continuous /health + /version sampling to CSV
│   └── evidence/                 Local measurement CSVs (git-ignored demo artefacts)
├── terraform/
│   ├── bootstrap/                Remote state bucket (versioned, encrypted, public access blocked)
│   ├── environments/prod/        Root module: wires every module, S3 backend with locking
│   └── modules/
│       ├── networking/           VPC, two public subnets, IGW, route table
│       ├── security/             ALB and EC2 security groups
│       ├── iam/                  EC2, CodeDeploy, CodeBuild and CodePipeline roles
│       ├── compute/              Launch template + AL2023 bootstrap (Node 22, CodeDeploy agent,
│       │                         CloudWatch agent, SSM)
│       ├── autoscaling/          Initial blue Auto Scaling group (handed to CodeDeploy)
│       ├── loadbalancer/         ALB, single target group, HTTP listener
│       ├── storage/              Versioned, encrypted artifact bucket
│       ├── monitoring/           Log groups, two alarms, SNS topic
│       ├── codedeploy/           Application, deployment group, rollback and alarm config
│       └── pipeline/             CodeBuild project + CodePipeline (4 stages)
└── docs/
    ├── ARCHITECTURE.md           Full architecture, workflow and lifecycle diagrams
    ├── DEMO-EVIDENCE.md          Verified deployment evidence and availability data
    ├── DEMO-GUIDE.md             Faculty demonstration script, viva questions, safety rules
    ├── release-plan.md           Historical V2/V3 release plan and design rationale
    ├── integration-checklist.md  Historical acceptance checklist
    ├── INTEGRATION.md            Verified networking and ASG baseline records
    ├── IAM-PREREQUISITES.md      IAM and KMS prerequisites and verification boundaries
    └── ASG-OWNERSHIP.md          Terraform → CodeDeploy fleet ownership handover
```

## 14. Local application setup

Requirements: Node.js 22.x and npm 10.x. No database, Docker, Redis or AWS credentials are needed.

```bash
cd application
npm ci            # reproducible install from package-lock.json
npm test          # 28 tests (Linux/WSL); 24 pass + 4 skipped on Windows
npm start         # serves on http://localhost:8080
```

Use another port if 8080 is already taken locally:

```bash
PORT=8081 npm start          # Linux / macOS / WSL
set PORT=8081 && npm start   # Windows cmd
```

The four skipped Windows tests exercise `SIGTERM`/`SIGINT` draining, which requires POSIX signal
delivery; they are not weakened, and CodeBuild runs the full suite on Linux. Details:
[application/README.md](application/README.md).

To reproduce the build's local checks without AWS:

```bash
bash deployment/scripts/verify_artifact.sh          # AppSpec, hooks, bash -n, line endings
bash deployment/ci/test_appspec_validation.sh       # 23 AppSpec regression cases
bash deployment/scripts/package_artifact.sh --zip   # stage + local zip for inspection
```

## 15. Faculty demonstration

The full 10–15 minute script — what to show, in what order, the viva questions and the safety rules —
is in **[docs/DEMO-GUIDE.md](docs/DEMO-GUIDE.md)**.

The demonstration uses **existing execution history plus the live V2 application**. It requires no new
deployment.

> **Do not click `Retry`, `Release change`, or a manual rollback during the demonstration.**
> Automatic triggering is enabled on `main`, and `main` still contains the intentional V3 failure.
> Either action starts a real execution that builds 3.0.0 and waits at `ProductionApproval`.

## 16. Team contributions

| Member 1 — infrastructure and operations | Member 2 — application and delivery |
| --- | --- |
| AWS infrastructure architecture | CampusEvents application (UI, API, logging, graceful shutdown) |
| Terraform provisioning and remote state | Automated application tests (28 tests incl. process lifecycle) |
| Networking, subnets, security groups | `buildspec.yml` (CodeBuild phases, artifact definition) |
| EC2, launch template, ASG and ALB configuration | DevSecOps gates: `npm audit`, Trivy vulnerability and secret scans |
| IAM roles, policies and instance profile | `appspec.yml` and the lifecycle hook scripts |
| CodeDeploy application, deployment group, rollback and alarm configuration | Release artifact packaging, manifest and verification tooling |
| Independent release reviews | V2 and V3 release preparation and version bump |
| Deployment and rollback observation | Corrected `AfterAllowTraffic` failure implementation |
| Failed-fleet cleanup and cost management | Availability monitoring and evidence collection |

Contribution details and the verification method are in
[docs/DEMO-GUIDE.md § 11](docs/DEMO-GUIDE.md#11-division-of-responsibilities).

## 17. Cost management and resource cleanup

Hourly-billing components in this stack:

| Resource | Billing model | Note |
| --- | --- | --- |
| Application Load Balancer | Hourly + LCU | The dominant fixed cost; billed whether or not traffic flows |
| EC2 instances (2 × `t3.micro`) | Hourly (per second, minimum 60 s) | One fleet at rest; a second fleet exists only during a deployment |
| EBS volumes (8 GB gp3 each) | GB-month | Deleted on instance termination |
| CodeBuild | Per build minute (`BUILD_GENERAL1_SMALL`) | ~40 s per build in the observed executions |
| S3 (artifacts + state) | Storage + requests | Small; versioning retains superseded artifacts |
| CloudWatch Logs | Ingestion + storage | 7-day retention on both log groups |
| CodePipeline | Per active pipeline per month | One pipeline |
| SNS / KMS / IAM / CodeDeploy | No charge for this usage | CodeDeploy EC2 deployments are not billed per deployment |

Cleanup order (from [docs/ASG-OWNERSHIP.md](docs/ASG-OWNERSHIP.md), extended with the evidence step):

1. Export the deployment records, execution IDs and measurement CSVs — they are the evidence.
2. Disable automatic pipeline execution (`detect_changes = false`) and confirm no deployment or
   rollback is active.
3. Identify every ReleaseGuard original and replacement Auto Scaling group through the CodeDeploy API,
   then scale down and delete them.
4. Destroy the pipeline and deployment group (`terraform destroy` on the `pipeline` and `codedeploy`
   modules).
5. Destroy the remaining stack (`terraform destroy` in `terraform/environments/prod`) — ALB, target
   group, instances, security groups, VPC.
6. Verify that no EC2 instances, load balancers or target groups remain, and confirm in Billing.
7. Keep the state bucket (`releaseguard-tfstate-398915901504`, `prevent_destroy = true`) until cleanup
   is verified.

The artifact bucket has `force_destroy = false` and the state bucket is protected, so neither can be
deleted by an accidental `terraform destroy`.

## 18. Known limitations and future scope

**Limitations, stated as they are:**

- **No HTTPS listener.** The ALB serves HTTP on port 80 only; there is no ACM certificate and no
  redirect. Acceptable for a demonstration, not for real traffic.
- **No customer-managed KMS key.** Artifacts use the AWS-managed `alias/aws/s3` key. A CMK with its own
  key policy would be required under stricter compliance regimes.
- **Instances sit in public subnets.** There is no NAT gateway, so the instances carry public IPs and
  reach the npm registry directly. A private-subnet design with NAT (or an offline artifact strategy)
  would be the production shape.
- **`npm ci` runs on the instance** during `AfterInstall`, so a deployment depends on registry
  availability. Shipping a vendored dependency tree would remove that dependency.
- **No log rotation inside the bundle.** `/var/log/releaseguard/application.log` grows until a
  logrotate policy is added; only the CloudWatch log group has retention.
- **Availability evidence is a sample.** Probes run about once per second from one client. A 100 %
  probe success rate does not prove that every user request succeeded, and an outage shorter than the
  sampling interval can fall between samples. No zero-downtime guarantee is claimed anywhere.
- **Notification delivery is not evidenced.** The SNS topic, its policy, both alarm actions and the
  CodeDeploy trigger are configured in Terraform, but no subscription is declared there and no
  delivered notification is recorded in this repository.
- **`main` carries the demonstration failure.** Until the V3 fault is reverted, `main` is not a
  releasable branch; the next real release must come from a branch without
  `deployment/scripts/after_allow_traffic.sh`.
- **Windows test coverage is partial.** Four POSIX-signal tests are skipped on Windows by design.

**Future scope:**

- HTTPS with ACM + Route 53, and a WAF in front of the ALB.
- Private subnets with a NAT gateway (or VPC endpoints plus a vendored dependency strategy).
- A customer-managed KMS key for pipeline artifacts, with key policies scoped to the two service roles.
- EventBridge rules for pipeline failure alerting, and an SNS email subscription for the alerts topic.
- Automated post-deployment verification against the public endpoint as part of the pipeline.
- Multi-environment promotion (staging → production) reusing the same modules.
- Revert the V3 demonstration fault and release 4.0.0 from a clean branch.

## 19. Detailed documentation

| Document | Contents |
| --- | --- |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Full infrastructure diagram, CI/CD workflow with failure paths, CodeDeploy lifecycle diagrams for the successful V2 release and the V3 rollback, and the verified resource inventory |
| [docs/DEMO-EVIDENCE.md](docs/DEMO-EVIDENCE.md) | Every deployment ID and console link, build gate results, rollback evidence, and the calculated availability figures for the V2 and corrected-V3 windows |
| [docs/DEMO-GUIDE.md](docs/DEMO-GUIDE.md) | 10–15 minute faculty demonstration script, viva questions and answers, safety rules, division of responsibilities |
| [docs/release-plan.md](docs/release-plan.md) | Historical V2/V3 release plan: scope, invariants, measurement plan and the pre-traffic vs post-traffic design correction |
| [docs/integration-checklist.md](docs/integration-checklist.md) | Historical acceptance checklist, kept with its original evidence states |
| [docs/IAM-PREREQUISITES.md](docs/IAM-PREREQUISITES.md) | IAM policies, KMS key inspection and verification boundaries |
| [docs/ASG-OWNERSHIP.md](docs/ASG-OWNERSHIP.md) | Terraform → CodeDeploy fleet ownership handover and teardown order |
| [docs/INTEGRATION.md](docs/INTEGRATION.md) | Verified networking and ASG baseline records |
| [application/README.md](application/README.md) | Application contract, design decisions and test inventory |
| [deployment/README.md](deployment/README.md) | Deployment contract, hook reference and local validation steps |
| [terraform/modules/pipeline/README.md](terraform/modules/pipeline/README.md) | Pipeline module inputs, IAM requirements and artifact encryption contract |
| [scripts/README.md](scripts/README.md) | Availability measurement tool usage and output format |

---

*IT317E — UC03. ReleaseGuard is an academic project; the deployment evidence in these documents comes
from a real AWS account in `ap-south-1`, not from a simulation.*
