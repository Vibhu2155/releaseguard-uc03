# ReleaseGuard UC03 — Architecture

![ReleaseGuard AWS Architecture](images/aws-architecture.png)

[Open full architecture](images/aws-architecture.svg) · [Presenter notes and regeneration](diagrams/README.md)

The coloured arrows follow the legend on each image. Blue and Green each span the same two subnets. The Green fleet exists only during replacement or pending cleanup. Terraform handed off the original ASG without destroying it. CodeDeploy copies the serving group and manages its successors.

![V3 post-traffic failure and automatic recovery to V2](images/blue-green-rollback.png)

[Open full rollback sequence](images/blue-green-rollback.svg) · [Deployment evidence](DEMO-EVIDENCE.md)

This document describes the infrastructure that is actually deployed, the CI/CD path that releases it,
and the CodeDeploy lifecycle that was observed on the real deployments. Everything here is checked
against the Terraform in `terraform/` and against the deployment records summarised in
[DEMO-EVIDENCE.md](DEMO-EVIDENCE.md) — not against an intended design.

**Mermaid diagram conventions**:

| Line style | Meaning |
| --- | --- |
| Solid arrow `-->` | CI/CD control flow, or an operational action |
| Thick arrow `==>` | Build artifact flow |
| Dotted arrow `-.->` | Terraform provisioning, resource reference, or a transient/conditional path |
| Arrow labelled `HTTP` | Real end-user traffic |

---

## 1. Implemented infrastructure

<details>
<summary>Show detailed Mermaid diagram</summary>

```mermaid
flowchart TB
    DEV["Developer workstation<br/>git push / pull request"]
    REPO["GitHub repository<br/>Vibhu2155/releaseguard-uc03<br/>branch main"]

    subgraph IAC["Infrastructure as code — operator machine"]
        TFROOT["Terraform root module<br/>terraform/environments/prod"]
        TFMOD["Child modules<br/>networking · security · iam · compute · autoscaling<br/>loadbalancer · storage · monitoring · codedeploy · pipeline"]
        TFSTATE[("Remote state<br/>s3://releaseguard-tfstate-398915901504<br/>versioned · encrypted · state lock file")]
    end

    subgraph CICD["CI/CD control plane — ap-south-1"]
        CONN["AWS CodeConnections<br/>GitHub connection 201e41ed-…"]
        PIPE["AWS CodePipeline<br/>releaseguard-pipeline<br/>Source → Build → ProductionApproval → Deploy"]
        BUILD["AWS CodeBuild<br/>releaseguard-build<br/>standard:7.0 · Node.js 22 · Python 3.11"]
        APPROVAL{"Manual production approval<br/>ProductionApproval stage"}
        DEPLOY["AWS CodeDeploy<br/>releaseguard-app · group releaseguard-prod<br/>BLUE_GREEN · WITH_TRAFFIC_CONTROL · OneAtATime"]
        ART[("Amazon S3 artifact store<br/>releaseguard-artifacts-398915901504<br/>versioned · SSE AES256 · public access blocked")]
        KMS["AWS KMS<br/>AWS-managed key alias/aws/s3<br/>no customer-managed key"]
        ROLES["AWS IAM service roles<br/>releaseguard-codepipeline-role<br/>releaseguard-codebuild-role<br/>releaseguard-codedeploy-role<br/>releaseguard-ec2-role + instance profile"]
    end

    subgraph OBS["Observability and notification"]
        CWLOGS["CloudWatch Logs<br/>/releaseguard/prod/codebuild · 7 days<br/>/releaseguard/prod/application · 7 days"]
        ALARMS["CloudWatch alarms<br/>releaseguard-no-healthy-targets<br/>releaseguard-target-5xx"]
        SNS["Amazon SNS<br/>releaseguard-alerts"]
    end

    subgraph VPC["VPC vpc-03be7975118202508 · 10.0.0.0/16 · ap-south-1"]
        IGW["Internet Gateway<br/>igw-0c9f8c0da77acd3b9"]
        SNA["Public subnet · ap-south-1a<br/>10.0.1.0/24"]
        SNB["Public subnet · ap-south-1b<br/>10.0.2.0/24"]
        ALB["Application Load Balancer<br/>releaseguard-alb · HTTP :80"]
        TG["Target group releaseguard-tg<br/>HTTP :8080 · health check GET /health<br/>ONE target group for both fleets"]
        BLUE["Blue fleet — serving production<br/>ASG releaseguard-blue-asg · 2 × t3.micro<br/>AL2023 · Node.js 22 · systemd"]
        GREEN["Green fleet — temporary replacement<br/>ASG created by CodeDeploy per deployment<br/>exists only while a deployment runs"]
    end

    USERS["End users<br/>web browser"]

    %% ---- CI/CD control flow ----
    DEV -->|"push"| REPO
    REPO -->|"webhook"| CONN
    CONN --> PIPE
    PIPE --> BUILD
    PIPE --> APPROVAL
    APPROVAL -->|"approved"| DEPLOY

    %% ---- artifact flow ----
    BUILD ==>|"BuildArtifact"| ART
    ART ==>|"revision to deploy"| DEPLOY

    %% ---- Terraform provisioning ----
    TFROOT -.->|"provisions"| TFMOD
    TFROOT -.->|"reads/writes state"| TFSTATE
    TFROOT -.->|"provisions"| PIPE
    TFROOT -.->|"provisions"| DEPLOY
    TFROOT -.->|"provisions"| ALB
    TFROOT -.->|"provisions"| BLUE
    TFROOT -.->|"provisions"| ALARMS
    TFROOT -.->|"provisions"| SNS
    TFROOT -.->|"provisions"| ROLES
    TFROOT -.->|"provisions"| SNA
    TFROOT -.->|"provisions"| SNB
    TFROOT -.->|"provisions"| IGW

    %% ---- runtime relationships ----
    ROLES -.->|"assumed by"| PIPE
    ROLES -.->|"assumed by"| BUILD
    ROLES -.->|"assumed by"| DEPLOY
    ROLES -.->|"instance profile"| BLUE
    KMS -.->|"encrypts artifacts"| ART
    DEPLOY -.->|"creates / terminates"| GREEN
    DEPLOY -->|"registers instances"| TG
    ALARMS -.->|"deployment guardrails"| DEPLOY
    BLUE -->|"JSON logs"| CWLOGS
    GREEN -.->|"JSON logs"| CWLOGS
    CWLOGS -.-> ALARMS
    ALARMS -->|"ALARM / OK"| SNS
    DEPLOY -->|"deployment events"| SNS

    %% ---- end-user traffic ----
    USERS -->|"HTTP"| ALB
    ALB --> TG
    TG -->|"serving traffic"| BLUE
    TG -.->|"only during a deployment"| GREEN

    SNA -.-> IGW
    SNB -.-> IGW
    ALB -.->|"spans both public subnets"| SNA
    ALB -.-> SNB
```

</details>

Reading the diagram:

- **Only one target group exists.** `releaseguard-tg` is referenced once in the listener and once in
  the CodeDeploy deployment group. Blue and green instances register with the same target group, which
  is why no listener swap appears anywhere.
- **The green fleet is not permanent.** It is created by CodeDeploy
  (`COPY_AUTO_SCALING_GROUP`) when a deployment starts, and removed after a successful deployment
  (original fleet terminated after 10 minutes) or after a rollback. Between deployments the
  environment holds one fleet of two instances.
- **Every AWS resource is Terraform-managed except the replacement ASG**, which CodeDeploy creates at
  deployment time. The initial ASG was Terraform-provisioned and then handed over — see
  [ASG-OWNERSHIP.md](ASG-OWNERSHIP.md).
- **Encryption is AWS-managed.** `artifact_kms_key_arn = null`, so the pipeline and build artifacts use
  the AWS-managed `alias/aws/s3` key and the bucket's SSE-S3 default. No customer-managed key, no key
  policy of our own.
- **No NAT gateway.** Instances live in public subnets with public IPs and an `0.0.0.0/0 → IGW` route;
  outbound 443 is allowed so `npm ci` can reach the npm registry during `AfterInstall`.

---

## 2. CI/CD workflow and failure paths

<details>
<summary>Show detailed Mermaid diagram</summary>

```mermaid
flowchart TB
    PUSH["Developer pushes / merges to main"]
    HOOK["CodeConnections webhook<br/>DetectChanges = true"]
    SRC["CodePipeline — Source stage<br/>CODE_ZIP of main"]
    INSTALL["CodeBuild — install phase<br/>Node.js 22 assertion · Python 3.11 assertion<br/>pinned Trivy 0.77.0 · PyYAML 6.0.1"]
    TESTS["Application tests<br/>node --test + Supertest · 28 tests"]
    AUDIT["Dependency audit<br/>npm audit --audit-level=high"]
    TRIVYV["Trivy vulnerability scan<br/>--scanners vuln --severity HIGH,CRITICAL --exit-code 1"]
    TRIVYS["Trivy secret scan<br/>--scanners secret --exit-code 1"]
    APPSPEC["AppSpec validation<br/>verify_artifact.sh + 23-case regression suite"]
    PACK["Artifact packaging<br/>21 files · appspec.yml at archive root<br/>release-manifest.json"]
    S3ART[("Encrypted S3 artifact<br/>BuildArtifact")]
    APPROVAL{"ProductionApproval<br/>manual action"}
    DEPLOY["CodeDeploy blue-green deployment<br/>replacement fleet · lifecycle hooks · traffic shift"]
    RESULT["ValidateService → BlockTraffic → AllowTraffic → AfterAllowTraffic"]
    ROLLBACK["CodeDeploy automatic rollback<br/>DEPLOYMENT_FAILURE"]
    REJECTED["Execution stops<br/>no traffic moves"]
    FAIL["Build FAILS<br/>no artifact uploaded<br/>Deploy stage never runs"]

    PUSH --> HOOK --> SRC --> INSTALL --> TESTS --> AUDIT --> TRIVYV --> TRIVYS --> APPSPEC --> PACK
    PACK ==>|"uploaded by the pipeline"| S3ART
    S3ART ==> APPROVAL
    APPROVAL -->|"approved"| DEPLOY
    APPROVAL -->|"rejected"| REJECTED
    DEPLOY --> RESULT
    RESULT -.->|"hook exits non-zero"| ROLLBACK

    INSTALL -.->|"wrong Node/Python version"| FAIL
    TESTS -.->|"any test fails"| FAIL
    AUDIT -.->|"high or critical advisory"| FAIL
    TRIVYV -.->|"vulnerability found"| FAIL
    TRIVYS -.->|"secret found"| FAIL
    APPSPEC -.->|"schema / hook / line-ending defect"| FAIL
    PACK -.->|"inventory or manifest mismatch"| FAIL
```

</details>

Gate order is deliberate: the cheap structural checks (toolchain, tests) run before the slow Trivy
database download, and the artifact is only packaged once every check has passed. Each failure edge
terminates the build — `buildspec.yml` contains no `|| true` and no skipped scan.

---

## 3. CodeDeploy lifecycle map (EC2/On-Premises, blue-green)

The event names below are the EC2/On-Premises lifecycle events, not the ECS or Lambda variants.
`DownloadBundle`, `Install`, `BlockTraffic` and `AllowTraffic` are performed by the CodeDeploy agent;
the rest are hooks declared in `appspec.yml`.

<details>
<summary>Show detailed Mermaid diagram</summary>

```mermaid
flowchart LR
    S["ApplicationStop<br/>previous revision's script"] --> DB["DownloadBundle"]
    DB --> BI["BeforeInstall"]
    BI --> IN["Install<br/>file mappings + permissions"]
    IN --> AI["AfterInstall<br/>npm ci · systemd unit"]
    AI --> AS["ApplicationStart<br/>systemctl restart"]
    AS --> VS["ValidateService<br/>/health · /version · /"]
    VS --> BT["BlockTraffic<br/>deregister original instance"]
    BT --> AT["AllowTraffic<br/>register replacement instance"]
    AT --> AAT["AfterAllowTraffic<br/>post-traffic validation"]

    VS -.->|"fails: d-8UDPWNZ6M<br/>nothing registered yet"| CONTAIN["Pre-traffic containment<br/>no rollback deployment created"]
    AAT -.->|"fails: d-0KF5GU17M<br/>replacement already serving"| RB["Automatic rollback<br/>d-BQR4WRUW9"]
```

</details>

The position of `ValidateService` **before** `BlockTraffic`/`AllowTraffic` is the whole reason the two
V3 attempts produced different outcomes:

| Hook | Runs when | Traffic state | A failure here means |
| --- | --- | --- | --- |
| `ValidateService` | after the replacement instance is installed and started, **before** any target-group registration | no traffic has moved | the deployment is stopped while production is untouched — containment, not rollback |
| `AllowTraffic` | the agent registers the replacement instance with the target group | traffic rerouting starts | (agent-run; cannot be overridden by a hook) |
| `AfterAllowTraffic` | after that registration | the replacement instance is receiving production traffic | a post-traffic failure, which is what forces an automatic rollback |

---

## 4. Steady state versus deployment state

<details>
<summary>Show detailed Mermaid diagram</summary>

```mermaid
flowchart TB
    subgraph STEADY["Steady state — between deployments"]
        direction LR
        S1["ALB listener :80"] --> S2["Target group releaseguard-tg"] --> S3["Active fleet<br/>2 healthy instances"]
    end

    subgraph DURING["During a blue-green deployment"]
        direction LR
        D1["ALB listener :80"] --> D2["Same target group releaseguard-tg"]
        D2 --> D3["Original fleet<br/>deregistered instance by instance"]
        D2 --> D4["Replacement fleet (temporary)<br/>registered instance by instance"]
    end
```

</details>

Both fleets are registered with the same target group, so during the shift the ALB answers from
whichever fleet the request lands on. That is observable in the measurement data: in the corrected V3
window, 47 of 110 probes during the shift returned `3.0.0` while the rest returned `2.0.0`
(see [DEMO-EVIDENCE.md § 6](DEMO-EVIDENCE.md#6-corrected-v3-window-and-automatic-rollback)).

---

## 5. Successful blue-green deployment: V1 → V2 (`d-TWOC5SX6M`)

<details>
<summary>Show detailed Mermaid diagram</summary>

```mermaid
sequenceDiagram
    autonumber
    participant U as End users
    participant TG as Target group releaseguard-tg
    participant B as Blue fleet — V1 1.0.0
    participant CD as AWS CodeDeploy
    participant G as Green fleet — V2 2.0.0 (temporary)

    Note over B,U: Healthy V1 production — 2 healthy targets, /version reports 1.0.0
    CD->>G: COPY_AUTO_SCALING_GROUP — launch replacement instances
    CD->>G: ApplicationStop → DownloadBundle → BeforeInstall → Install
    CD->>G: AfterInstall (npm ci --omit=dev) → ApplicationStart (systemd)
    CD->>G: ValidateService — GET /health, /version = 2.0.0, GET /
    G-->>CD: hook exits 0
    CD->>B: BlockTraffic — deregister the original instance
    CD->>TG: register the replacement instance
    CD->>G: AllowTraffic — replacement instance now receives traffic
    Note over TG: requests move from 1.0.0 to 2.0.0 across the fleet
    CD->>G: AfterAllowTraffic — passes for revision 2.0.0
    CD->>B: original fleet retired after the 10-minute termination wait
    Note over U: d-TWOC5SX6M Succeeded — production serves 2.0.0, one fleet remains
```

</details>

The version transition is what proves traffic really moved: the continuous measurement for this
deployment window recorded `1.0.0` responses and then `2.0.0` responses with no failed health probe
(see [DEMO-EVIDENCE.md § 5](DEMO-EVIDENCE.md#5-v2-deployment-window-d-twoc5sx6m)).

---

## 6. V3 attempt 1 — pre-traffic containment (`d-8UDPWNZ6M`)

The first V3 revision put the deliberate failure in `ValidateService`. Because that hook runs **before**
the replacement instance is registered with the target group, no production request ever reached 3.0.0
and CodeDeploy reported that automatic rollback was not required.

<details>
<summary>Show detailed Mermaid diagram</summary>

```mermaid
flowchart TB
    A["Green fleet installed with 3.0.0<br/>AfterInstall + ApplicationStart succeeded"] --> B["ValidateService<br/>deliberate failure for revision 3.0.0"]
    B --> C["Deployment d-8UDPWNZ6M — status Failed"]
    C --> D["CodeDeploy reports:<br/>automatic rollback not required<br/>traffic rerouting had not started"]
    D --> E["PRE-TRAFFIC CONTAINMENT<br/>no production request reached V3<br/>no rollback deployment was created"]
    E --> F["Subsequent ManualStageRetry<br/>operator-initiated retry of the Deploy stage<br/>an operational retry — NOT an automatic rollback"]
```

</details>

This outcome is **not** a rollback and is never described as one:

| | Pre-traffic containment (`d-8UDPWNZ6M`) | Automatic rollback (`d-0KF5GU17M` → `d-BQR4WRUW9`) |
| --- | --- | --- |
| Failing hook | `ValidateService` | `AfterAllowTraffic` |
| Was the replacement fleet registered with the target group? | No | Yes — it was serving traffic |
| Did any production request reach the bad revision? | No | Yes, briefly (see § 7) |
| Rollback deployment created | **No** | **Yes** — `d-BQR4WRUW9`, creator `codeDeployRollback` |
| What it proves | the gate stops a bad release before traffic moves | CodeDeploy restores the previous revision after traffic has moved |

The `ManualStageRetry` that followed was an **unauthorised operational retry** of the Deploy stage by a
person, not a CodeDeploy action. It is not evidence of automatic rollback and is documented as an
operational event only.

---

## 7. Corrected V3 — post-traffic failure and automatic rollback (`d-0KF5GU17M` → `d-BQR4WRUW9`)

The failure was moved to `AfterAllowTraffic`, the first hook that runs once the replacement instance is
a traffic target. `ValidateService` and `AllowTraffic` therefore had to succeed before the deliberate
failure could occur.

<details>
<summary>Show detailed Mermaid diagram</summary>

```mermaid
sequenceDiagram
    autonumber
    participant U as End users
    participant TG as Target group releaseguard-tg
    participant B as Blue fleet — V2 2.0.0
    participant CD as AWS CodeDeploy
    participant G as Green fleet — V3 3.0.0 (temporary)

    Note over B,U: Production serving V2 2.0.0 — both ALB targets healthy
    CD->>G: replacement fleet created (COPY_AUTO_SCALING_GROUP)
    CD->>G: Install 3.0.0 → AfterInstall → ApplicationStart
    CD->>G: ValidateService — SUCCEEDS (the application itself is healthy)
    CD->>B: BlockTraffic — original instance deregistered
    CD->>G: AllowTraffic — SUCCEEDS, replacement registered with the same target group
    Note over TG: both fleets answering — 47 of 110 probes during the shift return 3.0.0
    CD->>G: AfterAllowTraffic — FAILS deliberately for revision 3.0.0
    Note over CD: deployment d-0KF5GU17M marked Failed
    CD->>CD: auto_rollback_configuration fires on DEPLOYMENT_FAILURE
    CD->>G: replacement instances deregistered from the target group
    CD->>B: previous revision restored and re-registered
    Note over CD: rollback deployment d-BQR4WRUW9 — creator codeDeployRollback — Succeeded (~2 min 22 s)
    Note over U: /version returns 2.0.0 again — 574 consecutive 2.0.0 probes after the shift
    Note over G: unused V3 replacement fleet removed under Master Review #39
```

</details>

Three independent facts establish that this was a real rollback rather than a coincidence:

1. **The rollback deployment exists** — `d-BQR4WRUW9`, with `codeDeployRollback` as its creator and
   status `Succeeded`. CodeDeploy only creates one when `auto_rollback_configuration` fires.
2. **Traffic had already moved** — the continuous measurement recorded 47 `3.0.0` responses inside the
   deployment window, so this was not a pre-traffic containment.
3. **Production recovered to the previous revision** — after the shift, 574 consecutive probes returned
   `2.0.0`, both ALB targets reported healthy and the public endpoints answered HTTP 200.

---

## 8. Final cleanup — removing the unused replacement fleet

After the rollback, the 3.0.0 replacement fleet had no role: it was deregistered from the target group
and no longer receiving traffic. It was removed under **Master Review #39**, leaving one fleet of two
healthy instances serving V2.0.0.

<details>
<summary>Show detailed Mermaid diagram</summary>

```mermaid
flowchart LR
    A["Rollback d-BQR4WRUW9 Succeeded<br/>V2 2.0.0 serving traffic"] --> B["3.0.0 replacement fleet<br/>deregistered, idle"]
    B --> C["Master Review #39<br/>cleanup of the failed fleet approved"]
    C --> D["Replacement ASG scaled down and deleted<br/>instances terminated"]
    D --> E["Final state:<br/>one fleet · 2 healthy ALB targets<br/>/version = 2.0.0 · /health = 200"]
```

</details>

The cleanup changed no application code, no Terraform resource and no deployment record. The failed and
rollback deployment records were kept — they are the evidence.

---

## 9. Verified resource inventory

Every value below is read from the Terraform in this repository and from the verified records in
[INTEGRATION.md](INTEGRATION.md) and [IAM-PREREQUISITES.md](IAM-PREREQUISITES.md).

### Network

| Resource | Value |
| --- | --- |
| VPC | `vpc-03be7975118202508`, `10.0.0.0/16`, DNS support and hostnames enabled |
| Public subnet A | `subnet-0929851897fed7ee1`, `10.0.1.0/24`, ap-south-1a, auto-assign public IP |
| Public subnet B | `subnet-0757ddb452dfb4e63`, `10.0.2.0/24`, ap-south-1b, auto-assign public IP |
| Internet Gateway | `igw-0c9f8c0da77acd3b9` |
| Route table | `rtb-0df28d6467c5e4b5a`, `0.0.0.0/0 → IGW` |
| NAT gateway | none (deliberate; instances are public) |
| Security group `releaseguard-alb-sg` | ingress TCP 80 from `0.0.0.0/0`; egress TCP 8080 to `releaseguard-ec2-sg` |
| Security group `releaseguard-ec2-sg` | ingress TCP 8080 from `releaseguard-alb-sg` only; egress TCP 443 to `0.0.0.0/0`; SSH not opened |

### Load balancing

| Resource | Value |
| --- | --- |
| ALB | `releaseguard-alb`, internet-facing, IPv4, both public subnets, `drop_invalid_header_fields = true` |
| Listener | HTTP `:80`, default action forward |
| Target group | `releaseguard-tg`, HTTP `:8080`, target type `instance`, `deregistration_delay = 30` |
| Health check | `GET /health`, matcher `200`, interval 15 s, timeout 5 s, healthy 2, unhealthy 3 |
| Number of target groups | **1** — shared by the blue and green fleets |

### Compute

| Resource | Value |
| --- | --- |
| Launch template | `releaseguard-launch-template`, `ami-09a29275b0463f8dd`, `t3.micro` |
| Storage | 8 GB `gp3`, encrypted, delete on termination |
| Metadata | IMDSv2 required (`http_tokens = required`) |
| Bootstrap (`userdata.sh`) | `nodejs22` + npm, CodeDeploy agent 2.1.4, CloudWatch agent, SSM agent, `releaseguard` system user, `/opt/uc03-app`, `/var/log/releaseguard` |
| Auto Scaling group | `releaseguard-blue-asg`, min/desired/max `2/2/2`, health check `EC2`, grace period 300 s, registered with `releaseguard-tg` |
| Ownership after handover | CodeDeploy (`removed { … destroy = false }` + `ignore_changes = [autoscaling_groups]`) |

### Deployment

| Setting | Value |
| --- | --- |
| CodeDeploy application | `releaseguard-app`, compute platform `Server` |
| Deployment group | `releaseguard-prod` |
| Deployment configuration | `CodeDeployDefault.OneAtATime` |
| Deployment style | `BLUE_GREEN` with `WITH_TRAFFIC_CONTROL` |
| Green fleet provisioning | `COPY_AUTO_SCALING_GROUP` |
| Ready timeout action | `CONTINUE_DEPLOYMENT` |
| Original fleet termination | `TERMINATE` after 10 minutes |
| Target group | `releaseguard-tg` (single `target_group_info` block) |
| Alarms wired into the deployment | `releaseguard-no-healthy-targets`, `releaseguard-target-5xx`, `ignore_poll_alarm_failure = false` |
| Auto rollback | enabled on `DEPLOYMENT_FAILURE` and `DEPLOYMENT_STOP_ON_ALARM` |
| Notifications | SNS trigger `releaseguard-deployment-notifications` on `DeploymentStart`, `DeploymentSuccess`, `DeploymentFailure`, `DeploymentStop`, `DeploymentRollback` |

### Pipeline and storage

| Resource | Value |
| --- | --- |
| Pipeline | `releaseguard-pipeline`, 4 stages, `detect_changes = true` |
| Source | CodeConnections, `Vibhu2155/releaseguard-uc03`, branch `main`, `CODE_ZIP` |
| Build project | `releaseguard-build`, `aws/codebuild/standard:7.0`, `LINUX_CONTAINER`, `BUILD_GENERAL1_SMALL`, no VPC config, `privileged_mode = false`, timeout 20 min |
| Build logs | CloudWatch `/releaseguard/prod/codebuild`, 7-day retention |
| Application logs | CloudWatch `/releaseguard/prod/application`, 7-day retention, shipped by the CloudWatch agent from `/var/log/releaseguard/application.log` |
| Artifact bucket | `releaseguard-artifacts-398915901504`, versioned, SSE `AES256`, all public access blocked, `BucketOwnerEnforced`, HTTPS-only bucket policy |
| Artifact encryption key | AWS-managed `alias/aws/s3` (`artifact_kms_key_arn = null`) |
| Terraform state | `s3://releaseguard-tfstate-398915901504`, versioned, encrypted, `use_lockfile = true`, `prevent_destroy` |
| IAM roles | `releaseguard-codepipeline-role`, `releaseguard-codebuild-role`, `releaseguard-codedeploy-role`, `releaseguard-ec2-role` (+ `releaseguard-ec2-profile`) |

### Monitoring

| Alarm | Metric | Condition | Missing data |
| --- | --- | --- | --- |
| `releaseguard-no-healthy-targets` | `AWS/ApplicationELB HealthyHostCount`, `Maximum` | `< 1` for 2 × 60 s | `missing` |
| `releaseguard-target-5xx` | `AWS/ApplicationELB HTTPCode_Target_5XX_Count`, `Sum` | `>= 5` for 2 × 60 s | `notBreaching` |

Both alarms publish to `releaseguard-alerts` on `ALARM` and `OK`. The topic policy allows the account
root and `cloudwatch.amazonaws.com`, restricted to alarms named `releaseguard-*` in account
`398915901504`.

---

## 10. Design decisions and accuracy notes

| Decision | Why | Trade-off |
| --- | --- | --- |
| One shared target group | CodeDeploy blue-green with EC2/On-Premises registers both fleets into one target group; a second group would require a listener swap that this deployment group does not perform. | Traffic during the shift is split across revisions, so a mixed-version window is expected and was measured. |
| `COPY_AUTO_SCALING_GROUP` | The replacement fleet inherits the launch template, subnets and target-group association without a second Terraform-managed ASG to keep in sync. | The replacement ASG is outside Terraform state and must be discovered through the CodeDeploy API. |
| `OneAtATime` | Replaces one instance at a time, so capacity is never fully withdrawn. | Success does not by itself guarantee both replacement instances passed — each was verified independently. |
| Manual approval stage | A human must confirm tests, scans, artifact identity and rollback readiness before any traffic moves. | A pipeline can wait indefinitely; there is no auto-approval path by design. |
| Failure in `AfterAllowTraffic` | Only a post-traffic failure forces a real rollback; `ValidateService` proves containment but produces no rollback deployment. | A brief mixed-version window is unavoidable in this design, and is measured rather than hidden. |
| `detect_changes = true` | The pipeline reacts to a merge on `main` without manual intervention. | Any merge — including a documentation merge — starts a build. Approval is the only thing standing between a build and production. |
| AWS-managed KMS key | No key policy to maintain, and `artifact_kms_key_arn = null` cannot reference a key that does not exist. | Not suitable where a customer-managed key is mandated. |
| Public subnets, no NAT | Avoids a NAT gateway cost and keeps the demonstration simple; instances need outbound HTTPS for `npm ci`. | Instances carry public IPs; the EC2 security group restricts inbound to the ALB only. |

**Accuracy notes**

- This document does not claim zero downtime. The measurement is a ~1 Hz client-side sample; an outage
  shorter than the sampling interval could pass between probes.
- The two V3 attempts are kept separate on purpose. `d-8UDPWNZ6M` is **pre-traffic containment**; only
  `d-0KF5GU17M` → `d-BQR4WRUW9` demonstrates **automatic rollback**.
- Notification *delivery* to a person is not evidenced: the SNS topic, its policy, both alarm actions
  and the CodeDeploy trigger exist in Terraform, but no subscription is declared there and no delivered
  message is recorded in this repository.
- The `ManualStageRetry` recorded after the pre-traffic failure was an operator action, not a CodeDeploy
  rollback, and is documented as such everywhere it appears.
