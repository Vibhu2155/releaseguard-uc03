# ReleaseGuard UC03 — Faculty Demonstration Guide

A 10–15 minute presentation built entirely on **existing execution history and the live V2
application**. Nothing in this guide requires a new deployment.

---

## 1. Purpose

The demonstration shows three things, in this order:

1. **A real automated release path** — a change cannot reach production without passing every gate and
   an explicit human approval.
2. **A real blue-green release** — traffic moved from V1 to V2 with both revisions observed in the
   measurement data.
3. **A real automatic rollback** — a deliberately failing revision was caught after traffic had shifted,
   and CodeDeploy restored the previous revision without manual intervention.

Everything is shown from the AWS console and the repository. No deployment is started during the
demonstration.

---

## 2. Safety rules — read before touching anything

> **Do not click `Retry`, `Release change`, `Start execution`, or a manual rollback in CodeDeploy
> during the demonstration.**
>
> Automatic pipeline triggering is **enabled** on `main`, and `main` still contains the intentional V3
> demonstration failure. Any of those actions starts a real execution that builds 3.0.0 and waits at
> `ProductionApproval`. It also risks an unauthorised retry — exactly the operational mistake documented
> in [DEMO-EVIDENCE.md § 7](DEMO-EVIDENCE.md#7-pre-traffic-containment-d-8udpwnz6m-and-the-manualstageretry).

Additional rules:

- **Read-only only.** Every command in § 6 is a `get`/`list`/`describe` call. Nothing writes.
- **Do not approve or reject** the pending `ProductionApproval` stage, if one exists.
- **Do not edit** `buildspec.yml`, `appspec.yml`, the Terraform, or the lifecycle scripts on the live
  branch during the session.
- **Do not run `terraform apply` or `terraform destroy`.**
- If a console page shows a *pending* approval, leave it pending. Point at it, explain it, move on.

---

## 3. Pre-demonstration checklist (5 minutes before)

Open these tabs in advance, in presentation order:

| # | Tab | URL |
| --- | --- | --- |
| 1 | Live CampusEvents dashboard | <http://releaseguard-alb-1318781330.ap-south-1.elb.amazonaws.com> |
| 2 | Pipeline view | <https://ap-south-1.console.aws.amazon.com/codesuite/codepipeline/pipelines/releaseguard-pipeline/view?region=ap-south-1> |
| 3 | CodeBuild history | <https://ap-south-1.console.aws.amazon.com/codesuite/codebuild/projects/releaseguard-build/history?region=ap-south-1> |
| 4 | CodeDeploy application | <https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/applications/releaseguard-app?region=ap-south-1> |
| 5 | Failed deployment `d-0KF5GU17M` | <https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/deployments/d-0KF5GU17M?region=ap-south-1> |
| 6 | Rollback deployment `d-BQR4WRUW9` | <https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/deployments/d-BQR4WRUW9?region=ap-south-1> |
| 7 | Target group `releaseguard-tg` | <https://ap-south-1.console.aws.amazon.com/ec2/home?region=ap-south-1#TargetGroups:> |
| 8 | Auto Scaling groups | <https://ap-south-1.console.aws.amazon.com/ec2/home?region=ap-south-1#AutoScalingGroups:> |
| 9 | CloudWatch alarms | <https://ap-south-1.console.aws.amazon.com/cloudwatch/home?region=ap-south-1#alarmsV2:> |
| 10 | Repository (this PR's branch or `main`) | <https://github.com/Vibhu2155/releaseguard-uc03> |
| 11 | PR #7 (the corrected failure) | <https://github.com/Vibhu2155/releaseguard-uc03/pull/7> |
| 12 | This repository's `docs/` folder | `docs/ARCHITECTURE.md`, `docs/DEMO-EVIDENCE.md` |

Terminal (optional, read-only):

```bash
# Confirm production is on V2 before you start
curl -s http://releaseguard-alb-1318781330.ap-south-1.elb.amazonaws.com/version
# {"version":"2.0.0","application":"CampusEvents"}
```

---

## 4. Presentation timeline (10–15 minutes)

| Minutes | Segment | Where |
| --- | --- | --- |
| 0:00 – 1:30 | Introduction and problem statement | Slides / talking |
| 1:30 – 3:30 | Architecture | `docs/ARCHITECTURE.md § 1` |
| 3:30 – 5:00 | Repository walkthrough | GitHub |
| 5:00 – 6:30 | Terraform module walkthrough | GitHub `terraform/` |
| 6:30 – 7:30 | Pipeline execution history | Console tab 2 |
| 7:30 – 8:30 | CodeBuild tests and security logs | Console tab 3 |
| 8:30 – 9:15 | S3 artifact verification | Console tab 3 + S3 |
| 9:15 – 9:45 | Manual approval evidence | Console tab 2 |
| 9:45 – 10:30 | Successful V2 deployment | Console tab 4 |
| 10:30 – 11:30 | Failed V3 lifecycle | Console tab 5 |
| 11:30 – 12:15 | Automatic rollback | Console tab 6 |
| 12:15 – 13:00 | EC2, ASG and ALB health | Console tabs 7–8 |
| 13:00 – 13:45 | CloudWatch and availability evidence | Console tab 9 + CSV |
| 13:45 – 14:30 | Live dashboard | Console tab 1 |
| 14:30 – 15:00 | Wrap-up: contributions, limitations, questions | — |

If time is short, drop § 5 steps 5 (Terraform) and 9 (approval) and keep the V3 + rollback story — that
is the part the assessment is about.

---

## 5. Step-by-step script

### Step 1 — Introduction and problem statement (0:00 – 1:30)

Say: *"Releasing a web app by hand means copying files onto a server and restarting it. Nothing checks
the build, nobody approves it, the server stops serving while it updates, and if it breaks, recovery
depends on somebody remembering what was there before. ReleaseGuard replaces that with one automated
path: build with gates, approve, deploy blue-green, roll back automatically if it fails."*

Show: `README.md § 1` (the four-problem table).

### Step 2 — Architecture (1:30 – 3:30)

Show: `docs/ARCHITECTURE.md § 1` — the full diagram.

Walk the four flows in the legend, not every box:

1. **Control flow** — GitHub → CodeConnections → CodePipeline → CodeBuild → approval → CodeDeploy.
2. **Artifact flow** — CodeBuild uploads `BuildArtifact` to the encrypted S3 bucket; CodeDeploy pulls
   that revision.
3. **Provisioning** — Terraform created everything except the replacement fleet that CodeDeploy creates
   per deployment.
4. **User traffic** — users → ALB `:80` → target group `releaseguard-tg` → the fleet serving production.

State the two points examiners usually probe:

- *"There is exactly one target group. Blue and green instances both register into it — no listener
  swap."*
- *"The green fleet is temporary. Between deployments there is one fleet of two instances."*

### Step 3 — GitHub repository walkthrough (3:30 – 5:00)

| Show | Say |
| --- | --- |
| `buildspec.yml` | Every phase is fail-fast: no `\|\| true`, no skipped scan. |
| `appspec.yml` | File mappings, `permissions` with **sequence** `type:` values, six lifecycle hooks. |
| `application/` | Small stateless app; `/health` and `/version` are what the ALB and CodeDeploy check. |
| `deployment/scripts/` | The hooks. `after_allow_traffic.sh` contains the deliberate V3 failure. |
| `deployment/ci/` | The AppSpec validator and its 23-case regression suite. |

Point out that `main` still contains the V3 fault, so `main` is not a releasable branch right now —
production runs the earlier V2.0.0 artifact.

### Step 4 — Terraform module walkthrough (5:00 – 6:30)

Open `terraform/environments/prod/main.tf` and scroll through the module calls, then open two modules:

- `terraform/modules/codedeploy/main.tf` — `BLUE_GREEN` + `WITH_TRAFFIC_CONTROL`,
  `COPY_AUTO_SCALING_GROUP`, `TERMINATE` after 10 minutes, both alarms wired,
  `auto_rollback_configuration` on `DEPLOYMENT_FAILURE` and `DEPLOYMENT_STOP_ON_ALARM`.
- `terraform/modules/loadbalancer/main.tf` — one `aws_lb_target_group`, health check `GET /health`,
  `deregistration_delay = 30`.

Also mention `terraform/environments/prod/backend.tf`: remote state in S3, encrypted, with a state lock
file. This is why the infrastructure is reviewable rather than hand-built.

### Step 5 — Pipeline execution history (6:30 – 7:30)

Console tab 2. Show the execution list and the four stages. Open the corrected V3 execution
`1807ee24-5b66-4a96-b365-d7b9b40a4bc8`.

Say: *"Source and Build succeeded. That is deliberate — a failed build would prove nothing about
rollback. The pipeline stopped at ProductionApproval until a person approved it, and only then did
Deploy run."*

### Step 6 — CodeBuild testing and security logs (7:30 – 8:30)

Console tab 3, build `releaseguard-build:88abcb5b-3583-407b-9e78-0cce8ae3c51f`. Show, in the log:

```
# tests 28   # pass 28   # fail 0   # skipped 0
found 0 vulnerabilities
[appspec-regression] 23 passed, 0 failed
artifact inventory: 21 files
== Build succeeded for 3.0.0 at b455bcc44c66ec8384cdba7b6aff87ab130e8d3e ==
```

Explain the two Trivy scans: `--scanners vuln --severity HIGH,CRITICAL --exit-code 1` and
`--scanners secret --exit-code 1`. Both are exit-code gates, not reports.

### Step 7 — S3 artifact verification (8:30 – 9:15)

In the build log, show the artifact/checksum lines and the manifest that POST_BUILD prints
(`releaseId`, `version`, `commit`, `commitSource`). Then open the artifact bucket in S3 and show the
versioned object.

Be honest here: *"Direct byte-level download of the pipeline artifact was denied (403) to the
member-2 IAM user, so the artifact identity was cross-checked through the CodeBuild-reported checksum
and the manifest printed in the build log rather than by pulling the zip myself."* That limitation is
recorded in [DEMO-EVIDENCE.md § 9](DEMO-EVIDENCE.md#9-evidence-that-is-unavailable).

### Step 8 — Manual approval evidence (9:15 – 9:45)

Still on the execution: point at the `ProductionApproval` stage and its action history — who approved,
when, and the `CustomData` text that lists what the approver had to confirm (tests, scans, artifact
identity, production readiness, rollback readiness).

Say: *"Nothing reaches EC2 without this. The stage has no `count` or `for_each`, so it cannot be
configured away."*

### Step 9 — Successful V2 deployment evidence (9:45 – 10:30)

Console tab 4. Open `d-TWOC5SX6M`: status **Succeeded**, event timeline showing the replacement fleet,
`ValidateService`, traffic shift and the original fleet retirement. Then show the availability evidence
for that window in [DEMO-EVIDENCE.md § 5](DEMO-EVIDENCE.md#5-v2-deployment-window-d-twoc5sx6m)
(5,463 of 5,466 requests, 99.95 %) and the retained CSV rows showing `1.0.0` → `2.0.0`.

### Step 10 — Failed V3 lifecycle evidence (10:30 – 11:30)

Console tab 5, deployment `d-0KF5GU17M`. Walk the event timeline in order and name the events:

1. `ValidateService` — **succeeded** (the 3.0.0 app was healthy).
2. `BlockTraffic` / `AllowTraffic` — **succeeded** (the replacement instance was registered).
3. `AfterAllowTraffic` — **failed** with
   `V3 demonstration: deliberate AfterAllowTraffic failure for revision 3.0.0`.
4. Deployment marked **Failed**.

Then show the earlier attempt `d-8UDPWNZ6M`, which failed in `ValidateService` **before** registration.
Say the sentence that matters: *"That one is pre-traffic containment — CodeDeploy reported no rollback
was needed because traffic had not moved. It is not a rollback."*

### Step 11 — Successful automatic rollback evidence (11:30 – 12:15)

Console tab 6, deployment `d-BQR4WRUW9`:

| Field | Value |
| --- | --- |
| Creator | `codeDeployRollback` |
| Status | `Succeeded` |
| Duration | ≈ 2 min 22 s |
| Result | previous revision (2.0.0) restored |

Cross-check with the measurement: 47 of 110 probes during the shift returned `3.0.0`, then 574
consecutive probes returned `2.0.0`. That is traffic-shifted → failed → recovered, in data.

### Step 12 — EC2, ASG and ALB target health (12:15 – 13:00)

Console tabs 7–8:

- Target group `releaseguard-tg`: **2 healthy targets**, 0 unhealthy, both in `healthy` state.
- Auto Scaling groups: **one** fleet remaining. The V3 replacement fleet was removed under Master Review
  #39.
- EC2 instances: two running instances, AL2023, `t3.micro`, no public SSH rule.

### Step 13 — CloudWatch monitoring and availability (13:00 – 13:45)

Console tab 9: both alarms in `OK` —
`releaseguard-no-healthy-targets` (`HealthyHostCount < 1`) and `releaseguard-target-5xx`
(`HTTPCode_Target_5XX_Count >= 5`). Explain that both are wired into the deployment group, so an alarm
during a deployment triggers `DEPLOYMENT_STOP_ON_ALARM` and a rollback.

Then show the log groups: `/releaseguard/prod/codebuild` (build gate output) and
`/releaseguard/prod/application` (JSON application logs, 7-day retention).

Finish with the availability table in
[DEMO-EVIDENCE.md § 6.3](DEMO-EVIDENCE.md#63-observed-availability-during-the-rollback-execution):
1,664 probes, 0 failures, 47 samples of 3.0.0, 574 consecutive 2.0.0 afterwards. Add the caveat:
*"This is a sample, not a zero-downtime guarantee."*

### Step 14 — Live CampusEvents dashboard (13:45 – 14:30)

Console tab 1: load the dashboard, filter by category, open an event. Then in a terminal:

```bash
curl -s http://releaseguard-alb-1318781330.ap-south-1.elb.amazonaws.com/health
curl -s http://releaseguard-alb-1318781330.ap-south-1.elb.amazonaws.com/version
```

Expected: `{"status":"healthy",…}` and `{"version":"2.0.0","application":"CampusEvents"}`. This is the
release that survived the failed deployment — same endpoint, same revision, before and after.

### Step 15 — Wrap-up (14:30 – 15:00)

Cover: division of responsibilities (§ 11), what the project does **not** do (§ 9), and one improvement
you would make next (HTTPS + private subnets, or an EventBridge alert on pipeline failure).

---

## 6. Read-only commands for the demonstration

```bash
# Pipeline state (read-only)
aws codepipeline get-pipeline-state --name releaseguard-pipeline --region ap-south-1

# The failed deployment and its rollback
aws deploy get-deployment --deployment-id d-0KF5GU17M --region ap-south-1
aws deploy get-deployment --deployment-id d-BQR4WRUW9 --region ap-south-1

# Which instances the failed deployment touched
aws deploy list-deployment-instances --deployment-id d-0KF5GU17M --region ap-south-1

# Target health right now
aws elbv2 describe-target-health \
  --target-group-arn "$(aws elbv2 describe-target-groups \
      --names releaseguard-tg --region ap-south-1 \
      --query 'TargetGroups[0].TargetGroupArn' --output text)" \
  --region ap-south-1

# Alarm states
aws cloudwatch describe-alarms --alarm-name-prefix releaseguard- --region ap-south-1
```

All of these are `get`/`list`/`describe` calls. None of them changes a resource.

---

## 7. Viva questions and answers

**1. What exactly is blue-green here, given that there is only one target group?**
Blue-green refers to the fleet, not to the listener. CodeDeploy provisions a replacement fleet, registers
its instances into the same `releaseguard-tg`, deregisters the original instances, and terminates them
after a waiting period. The load balancer never changes listener or target group — only which instances
are registered behind it.

**2. Why is there only one target group and not two?**
Because the deployment group is configured with a single `target_group_info` block. With two groups you
would also need a listener rule or default-action swap, which this deployment group does not perform.
One group keeps the configuration honest: CodeDeploy moves registration, nothing else.

**3. What is the difference between the two V3 attempts?**
`d-8UDPWNZ6M` failed in `ValidateService`, which runs *before* the replacement instance is registered —
no traffic moved, so CodeDeploy reported no rollback was required. That is pre-traffic containment.
`d-0KF5GU17M` failed in `AfterAllowTraffic`, which runs *after* registration — traffic had moved, so
CodeDeploy created rollback deployment `d-BQR4WRUW9`. Only the second one demonstrates automatic
rollback.

**4. How do you know traffic actually reached V3?**
The continuous measurement recorded 47 `3.0.0` responses out of 110 probes during the shift window, and
every one of them was HTTP 200. After the rollback, 574 consecutive probes returned `2.0.0`.

**5. Was the rollback manual?**
No. The rollback deployment's creator is `codeDeployRollback`, which is only set when
`auto_rollback_configuration` fires. It is enabled for `DEPLOYMENT_FAILURE` and
`DEPLOYMENT_STOP_ON_ALARM`.

**6. What stops a bad build from reaching production?**
Nine gates in CodeBuild, all fail-closed, plus the manual approval stage. If any gate exits non-zero,
CodeBuild fails, no `BuildArtifact` is produced, and the Deploy stage never runs.

**7. Why is a failed build not evidence of rollback?**
A build failure happens before any deployment exists. Rollback is a CodeDeploy behaviour that only
exists once a deployment is running. That is why the V3 failure was deliberately placed in a lifecycle
hook, not in the build.

**8. How is the artifact verified?**
Three times: at source (`verify_artifact.sh`), at the staging tree, and inside the generated zip
(schema, hook paths, `bash -n`, LF endings, executable bits, allowlisted inventory, manifest version vs
`package.json`). The build also records the resolved commit in `release-manifest.json`.

**9. Why does the pipeline build the merge commit and not the branch head?**
The source action uses `CODE_ZIP`, so CodeBuild resolves the merged revision on `main`. The merge commit
`b455bcc4` is content-identical to the approved revision `51d9c47` — verified with an empty `git diff`.

**10. What happens if someone merges to `main` right now?**
`detect_changes = true`, so an execution starts immediately: it builds 3.0.0, passes every gate, and
stops at `ProductionApproval`. Nothing reaches production unless a person approves. That is exactly why
this demonstration does not merge anything.

**11. Why 28 tests, and why are 4 skipped on Windows?**
The suite covers the HTTP contract, filtering, error envelopes, static assets, security headers, and
process lifecycle. Four tests send `SIGTERM`/`SIGINT` to a child process; Windows `child.kill` calls
`TerminateProcess` instead of delivering a signal, so they are skipped there with a reason. CodeBuild
runs on Linux and executes all 28.

**12. Why is there no NAT gateway?**
The instances live in public subnets with public IPs and an `0.0.0.0/0 → IGW` route, which is enough for
`npm ci` during `AfterInstall`. Inbound is restricted to the ALB security group on port 8080; SSH is not
opened at all. A production design would use private subnets plus NAT.

**13. What encryption is in place, and is there a customer-managed key?**
Artifacts are encrypted with SSE (AES256) in the bucket, and the pipeline uses the AWS-managed
`alias/aws/s3` key because `artifact_kms_key_arn = null`. There is deliberately no customer-managed key;
that is listed as a limitation, not as a feature.

**14. What are the IAM boundaries?**
Four roles, one per service: `releaseguard-codepipeline-role`, `releaseguard-codebuild-role`,
`releaseguard-codedeploy-role`, and `releaseguard-ec2-role` with an instance profile. No shared
administrator role, no `AdministratorAccess`, and the EC2 role reaches artifacts, CloudWatch Logs and SSM
only.

**15. Can you claim zero downtime?**
No. The measurement is a ~1 Hz client-side sample. 1,664 of 1,664 probes succeeded during the rollback
window, which means no probe failed — not that every request succeeded. An outage shorter than the
sampling interval could pass between probes.

**16. What would you fix first?**
HTTPS on the ALB with an ACM certificate and a redirect from HTTP, then private subnets with a NAT
gateway. Both are in the future-scope list in `README.md § 18`.

---

## 8. If something goes wrong

| Situation | What to do |
| --- | --- |
| The console session expires | Use the deployment IDs from this guide in the console search box; do not start a new execution. |
| The pipeline shows a **new** execution you did not expect | Do not approve it. Explain that automatic triggering is enabled, and that approval is the gate. |
| The dashboard does not load | `curl` `/health` and `/version` from the terminal instead; the ALB DNS name is in § 3. |
| An examiner asks to see a deployment live | Say plainly that the demonstration uses recorded evidence and a live application, and that a new deployment would require an approval and would re-run the intentional failure. |
| Someone asks why `main` differs from production | Because `main` carries the V3 demonstration fault; production runs the V2.0.0 artifact deployed before that fault was merged. |

---

## 9. What not to claim

- Do not claim **zero downtime**. Report the sampled figures and say they are samples.
- Do not describe `d-8UDPWNZ6M` as a rollback. It is pre-traffic containment.
- Do not describe the `ManualStageRetry` as an automatic rollback. It was an unauthorised operator retry.
- Do not claim an SNS notification was delivered. The topic and triggers are configured; delivery is not
  evidenced.
- Do not claim the artifact was downloaded and byte-verified. It was verified through the build-reported
  checksum and manifest.
- Do not claim HTTPS, WAF, a custom KMS key, or private subnets. None of them exist in this deployment.

---

## 10. Demonstration assets

| Asset | Location |
| --- | --- |
| Architecture and workflow diagrams | [ARCHITECTURE.md](ARCHITECTURE.md) |
| Deployment IDs, console links, availability tables | [DEMO-EVIDENCE.md](DEMO-EVIDENCE.md) |
| Project overview | [../README.md](../README.md) |
| Historical release plan and design rationale | [release-plan.md](release-plan.md) |
| Availability measurement tool | [../scripts/README.md](../scripts/README.md) |

---

## 11. Division of responsibilities

| Member 1 — infrastructure and operations | Member 2 — application and delivery |
| --- | --- |
| AWS infrastructure architecture | CampusEvents application (UI, API, logging, graceful shutdown) |
| Terraform provisioning and remote state | Automated application tests (28 tests, including process lifecycle) |
| Networking, subnets and security groups | `buildspec.yml` — CodeBuild phases and artifact definition |
| EC2 launch template, Auto Scaling group and ALB configuration | DevSecOps gates: `npm audit`, Trivy vulnerability and secret scans |
| IAM roles, policies and instance profile | `appspec.yml` and the lifecycle hook scripts |
| CodeDeploy application, deployment group, rollback and alarm configuration | Release artifact packaging, manifest and verification tooling |
| Independent release reviews | V2 and V3 application release preparation |
| Deployment and rollback observation | Corrected `AfterAllowTraffic` failure implementation |
| Failed-fleet cleanup and cost management | Availability monitoring and evidence collection |

How this was checked against the repository rather than taken on trust:

- **Member 1's areas** map to `terraform/` (networking, security, compute, autoscaling, loadbalancer,
  iam, codedeploy, monitoring, storage, pipeline), `docs/IAM-PREREQUISITES.md`,
  `docs/ASG-OWNERSHIP.md`, `docs/INTEGRATION.md` and the infrastructure commit history
  (`feature/infrastructure`, merged as PR #2).
- **Member 2's areas** map to `application/`, `deployment/`, `buildspec.yml`, `appspec.yml`,
  `scripts/measure_availability.py` and the application release history (`feature/application-cicd`
  merged as PR #1, plus `release/v2` PR #5 and `release/v3` PR #6).
- The corrected `AfterAllowTraffic` implementation is commit `51d9c47` on branch
  `fix/post-traffic-rollback`, merged as PR #7.
- The rollback observation and the fleet cleanup are recorded in
  [DEMO-EVIDENCE.md](DEMO-EVIDENCE.md), which draws on both members' records.
