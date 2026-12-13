# ReleaseGuard UC03 — integration and demo evidence checklist

> **Historical checklist — status superseded.** This document was the acceptance list used
> *before* the pipeline and the releases existed. Every AWS item that was pending here has
> since been observed on the real account: the pipeline ran, the build gates passed, V1 and
> V2 were released, V3 failed twice in two different places, and CodeDeploy performed an
> automatic rollback. The checklist is kept as written — the pending markers are the record
> of what was unknown at the time — with the final outcomes recorded in § 0 and in the
> closing summary. Verified results: [`docs/DEMO-EVIDENCE.md`](DEMO-EVIDENCE.md).

One list of everything that must be true before the demonstration is recorded,
split into what has been **verified locally** and what still needs **real AWS
evidence**.

Legend:

- `[x]` verified locally in this repository, with the command recorded here.
- `[ ]` **pending AWS verification** — cannot be checked without the provisioned
  environment. Not claimed.
- `[~]` partially verified: the local half is done, the AWS half is not.

Repository facts this checklist is built on: CampusEvents 1.0.0, branch
`feature/application-cicd`, pipeline module `terraform/modules/pipeline`,
deployment bundle `deployment/`, measurement tool `scripts/measure_availability.py`.

---

## 0. Release status — completed vs planned

| Item | State when planned | Basis | Final outcome on AWS |
| --- | --- | --- | --- |
| V1.0.0 (1.0.0) publicly accessible | **Completed** | Served by the corrected artifact from commit `d9f3f28` (reported by Member 1). The `/health`, `/version` and homepage checks in §1 are the observable side of it. | Released — deployment `d-1KZ8HYGW9` succeeded |
| P0 closure (failed deployment `d-207QKN66M`) | **Pending** | The AppSpec defect is fixed and gated locally (§5, §6), and a redeployment has since served V1. **Formal P0 closure still awaits Member 1's recorded redeployment evidence**; this repository does not close the failed deployment itself. | The schema gate now runs in every build (23/23 regression cases pass), and no later deployment failed in `BeforeInstall` for that reason. Formal P0 closure remains Member 1's record to close. |
| V2.0.0 | **Planned only** | `docs/release-plan.md` §2. No branch, no code, no deployment. | Released — deployment `d-TWOC5SX6M` succeeded; traffic moved 1.0.0 → 2.0.0 |
| V3.0.0 | **Planned only** | `docs/release-plan.md` §3. No branch, no code, no deployment. | Built and deployed twice: `d-8UDPWNZ6M` failed in `ValidateService` (pre-traffic containment, no rollback deployment); `d-0KF5GU17M` failed in `AfterAllowTraffic` |
| Automatic rollback | **Not demonstrated** | Requires the controlled V3 run in §12. No rollback deployment had been observed at the time of writing. | **Demonstrated** — rollback deployment `d-BQR4WRUW9`, creator `codeDeployRollback`, status `Succeeded`, ≈ 2 min 22 s, production restored to 2.0.0 |

The rows above are now closed on evidence, so V2 and V3 may be described as released and
rollback as demonstrated — with one qualification that must survive every retelling:
`d-8UDPWNZ6M` is **pre-traffic containment**, not a rollback. The single automatic-rollback
event is `d-0KF5GU17M` → `d-BQR4WRUW9`.


---

## 1. Initial V1 production health

- [x] `GET /health` through the ALB returned `200` with `{"status":"healthy"}`
      on 196 of 203 probes during the baseline run in §1.1.
- [x] `GET /version` through the ALB reported `1.0.0` on every successful
      version probe in §1.1.
- [x] `GET /` returns the CampusEvents dashboard (HTTP 200, HTML) — verified
      publicly through the ALB; the response itself was checked, not inferred.
- [ ] The homepage is captured as its own dated artefact (screenshot or saved
      HTML) for the demo evidence pack. The HTTP 200 above is already verified;
      this item is about the recording, not about the endpoint.
- [ ] The ALB target group shows both targets `healthy` in ap-south-1
      (Member 1 console evidence).
- [x] Baseline measurement captured and cross-checked — see §1.1.
- [x] Local equivalent: the same three endpoints return the same values from
      `npm start` (`node --test` covers all three; 28/28 tests pass).

### 1.1 V1 baseline measurement (recorded)

| Field | Value |
| --- | --- |
| Date | 12 December 2026 |
| Started (UTC) | 08:42:03.536 |
| Ended (UTC) | 08:47:04.587 |
| Duration | 301.1 s |
| Target interval | 1 s |
| Socket timeout | 3 s |
| Evidence file | `scripts/evidence/availability-20261212T084203Z.csv` (203 rows) |

| Health probes | Value |
| --- | --- |
| Requests | 203 |
| Successful | 196 |
| Failed | 7 |
| Observed success | 96.55 % |
| Successful latency min / mean / median / max | 50.82 / 483.81 / 80.17 / 3073.84 ms |
| Longest consecutive failure streak | 1 |

| Version probes | Value |
| --- | --- |
| Requests | 203 |
| Successful | 200 |
| Failed | 3 |
| Observed success | 98.52 % |
| Successful latency min / mean / median / max | 49.67 / 370.54 / 71.05 / 3435.63 ms |
| Versions observed | `1.0.0` × 200 |

Recorded alongside the run:

- All 7 health failures and all 3 version failures were **timeouts**.
- **No HTTP 5xx response was observed.**
- The terminal summary and the CSV were independently cross-checked and agree
  (203 rows; 196/7 health; 200/3 version; `1.0.0` only).

**How to read this baseline.** 96.55 % is the share of the probes that were
*sent* that succeeded. It is **not** 100 % availability and it is **not** a
measurement of confirmed production downtime: a client-side timeout means this
client gave up waiting on that request, not that the application stopped serving
other traffic. The cause of the intermittent timeouts is **unconfirmed**.
Correlation with ALB metrics (`TargetResponseTime`, `UnHealthyHostCount`,
target health history) and with the deployment event timeline has been requested
from Member 1 and is still outstanding. Until that correlation exists, describe
the baseline as "196 of 203 client health probes succeeded, 7 timed out" — not as
an outage.

## 2. CodeConnections authorization

- [x] The connection exists and its status is **AVAILABLE** — independently
      verified by Member 2. This confirms the connection object itself; it does
      not confirm that the Source action can read this repository (next items).
- [x] The repository owner has completed the GitHub app authorization for
      `Vibhu2155/releaseguard-uc03` — this is what an `AVAILABLE` connection
      means. It does **not** prove the repository is inside the app
      installation's repository list.
- [ ] The pipeline's Source action can list the `main` branch (a green Source
      stage, or a successful `GetSource` against this repository). Pending.
- [x] The module consumes the connection ARN as an input and creates no
      connection of its own (`terraform/modules/pipeline/main.tf`).

## 3. IAM permissions and artifact encryption

- [ ] CodeBuild service role can read/write the artifact bucket
      (`releaseguard-artifacts-398915901504`) and write to log group
      `/releaseguard/prod/codebuild`.
- [ ] CodePipeline service role can `codestar-connections:UseConnection` on the
      **actual** connection ARN, pass the CodeBuild project role, start builds,
      and call CodeDeploy.
- [ ] The bucket policy / KMS policy permits the roles; no `AdministratorAccess`
      workaround is in use.
- [ ] Decision recorded: whether `artifact_kms_key_arn` stays `null` (AWS-managed
      defaults) or a customer-managed key is supplied.
- [x] The module declares no IAM resources; roles arrive as inputs
      (`codebuild_role_arn`, `codepipeline_role_arn`).

## 4. Terraform integration

- [ ] The root module calls `terraform/modules/pipeline` with Member 1's real
      bucket, role ARNs, connection ARN and CodeDeploy names.
- [ ] `terraform plan` shows **two** new resources and no changes to Member 1's
      shared infrastructure.
- [x] `terraform fmt -check -recursive` and `terraform validate` pass
      (Terraform 1.15.8, hashicorp/aws 6.75.0).
- [x] The module declares exactly `aws_codebuild_project` and `aws_codepipeline`;
      no S3, KMS, SNS, IAM, networking or CodeDeploy resources.

## 5. First CodeBuild execution

Acceptance gates for the first real build — every line must be read out of the
CodeBuild log, not inferred from the buildspec:

- [ ] A build reaches `SUCCEEDED` on `aws/codebuild/standard:7.0`
      (an Ubuntu-based managed image, **not** Amazon Linux).
- [ ] The log shows **Node.js 22** selected by `runtime-versions`.
- [ ] The log shows **Python 3.11** selected by `runtime-versions`.
- [ ] The log shows **PyYAML 6.0.1** installed and importable, i.e. the
      post-install assertion passes.
- [ ] **The same Python interpreter** performs the dependency install and every
      validation call. The build prints `interpreter: <path>` and the PyYAML
      version line; both must come from the same `python3`, with no virtualenv in
      between. A mismatch fails the build in `install`, not in `build`.
- [ ] `npm ci` inside `application/` succeeds.
- [ ] All 28 Linux tests pass, `0` skipped.
- [ ] `npm audit --audit-level=high` reports 0 vulnerabilities.
- [ ] Both Trivy scans run and exit 0 (vulnerability and secret).
- [ ] The **AppSpec regression harness runs and reports 15 passed, 0 failed**
      (`deployment/ci/test_appspec_validation.sh`). A harness that is skipped,
      errors out, or reports a failure is a failed gate.
- [ ] The AppSpec schema validator reports `valid` for the **repository source**
      and the **staged artifact** — the two levels `buildspec.yml` actually runs.
      The build emits **no zip-level message**, so do not wait for one: the final
      AWS-generated `BuildArtifact` is a separate, post-build inspection (§6,
      §7.1), performed on the downloaded archive rather than from the build log.
- [ ] `release-manifest.json` is generated in the artifact.
- [x] The buildspec's phases, YAML validity and artifact configuration are
      verified locally; the staging tree is reproduced by
      `bash deployment/scripts/package_artifact.sh`.
- Note: locally the validator has only been exercised on Python 3.12 + PyYAML
  6.0.1. The 3.11 path exists in the buildspec but is unproven until this build
  runs.

## 6. Actual ZIP executable permissions and artifact contents

- [ ] In the **CodeBuild-produced** artifact, the five hook scripts plus
      `common.sh` are mode `0755`.
- [ ] `appspec.yml` is at the archive root and there is no nested ZIP.
- [ ] `appspec.yml` inside the artifact has **sequence** `permissions[].type`
      values (`- file`, `- directory`), not scalars — the exact defect that
      failed `d-207QKN66M`. The artifact's own copy is what the agent parses, so
      a valid repository file proves nothing about the archive.
- [ ] The artifact contains only the allowlisted runtime files: no
      `node_modules`, `.git`, `.env`, Terraform, tests, CI-only scripts
      (`deployment/ci/`), logs or nested ZIPs.
- [ ] `release-manifest.json` in the artifact identifies the **pipeline source
      revision** of that execution (see §7).
- [ ] The CodeDeploy agent can execute the hooks from the extracted bundle.
- [x] `package_artifact.sh` sets the modes explicitly and fails if a runtime
      script is not executable; `verify_artifact.sh` enforces it on the staged
      tree and the local ZIP.
- Note: the developer checkout is a DrvFs mount where `chmod` is a no-op, so mode
  bits can only be observed in the Linux CodeBuild artifact.

## 7. Release manifest source revision

- [ ] `release-manifest.json` inside the deployed artifact carries the same
      commit as the pipeline execution's source revision
      (`CODEBUILD_RESOLVED_SOURCE_VERSION`).
- [ ] Its `version` matches `application/package.json` (`1.0.0`).
- [ ] Its worktree metadata is clean — no `worktreeDirty: true`, and the commit
      source is the CodeBuild variable rather than a local git worktree.
- [x] The manifest is generated from `package.json` plus git/CodeBuild metadata,
      and `verify_artifact.sh` cross-checks the version.

### 7.1 CODE_ZIP source has no Git history

The Source action uses `OutputArtifactFormat: CODE_ZIP`, so CodeBuild receives a
plain archive of the branch — **no `.git` directory and no history**. Two
consequences must be checked, because they are the difference between a build
that looks right and one that is right:

- [ ] The manifest takes its commit from `CODEBUILD_RESOLVED_SOURCE_VERSION`.
      If that variable is ever empty, the manifest must say so rather than fall
      back to a plausible-looking local value.
- [ ] The AppSpec regression harness exercises its **reconstructed-fixture
      fallback**. Its historical case normally reads `appspec.yml` from commit
      `60b0ed5` via `git show`; with no history present it must rebuild an
      equivalent fixture and still assert that the pre-fix document is rejected.
      The log must show which path was taken, so a silently skipped historical
      case cannot be mistaken for a pass.
- [ ] The **actual AWS-generated** `BuildArtifact` zip is downloaded from the
      artifact bucket and inspected independently of CodeBuild's own checks:
      root `appspec.yml`, `permissions[].type` sequences, executable hook modes,
      allowlisted contents only, and a manifest whose source identity matches the
      execution's source revision.

Do not treat a locally built zip as evidence for these three items: the local
checkout has `.git`, so it takes the `git show` path and never proves the
fallback works.

## 8. Mandatory manual approval

- [ ] The `ProductionApproval` stage appears on every execution.
- [ ] The Deploy stage does not start while approval is pending.
- [ ] Rejecting the approval prevents deployment.
- [x] The stage and its Manual action carry no `count`, `for_each` or `dynamic`
      wrapper, so they cannot be conditionally omitted.

## 9. Automatic source triggering

- [ ] `detect_changes` is set as intended for the demo run (default `false`).
- [ ] After V1 readiness and owner approval, a merge to `main` starts an
      execution automatically once detection is enabled.
- [x] The variable and its description are verified in `variables.tf`.

## 10. Blue-green ASG lifecycle ownership

- [ ] CodeDeploy creates and terminates the replacement (green) instances.
- [ ] The ASG does **not** independently replace instances during a deployment.
- [ ] The ALB listener / target-group switch is performed by CodeDeploy only.
- [x] No hook script touches ALB listeners, target groups or ASGs
      (`deployment/scripts/*.sh` stop at the systemd unit).

## 11. Successful V2 deployment (see `docs/release-plan.md` §2)

- [ ] V2 PR reviewed and merged; `/version` still 1.0.0 until deployed.
- [ ] Build green, approval granted, deployment `Succeeded`.
- [ ] Measurement CSV shows `1.0.0` → `2.0.0` across the switch.
- [ ] Zero failed health probes is the goal, not the acceptance rule. Any failed
      probe is correlated with ALB metrics, target health and the deployment
      event timeline before it is called downtime — and equally, zero failed
      probes is not proof that no request failed (§13).
- [ ] The visible UI change is confirmed in a screenshot after the switch.

## 12. Controlled V3 failure and rollback (see `docs/release-plan.md` §3)

- [ ] Automatic rollback on deployment failure is **confirmed enabled** first.
- [ ] V3 build succeeds (this is a deployment-stage failure, not a build failure).
- [ ] `ValidateService` fails; the deployment is recorded as `Failed`.
- [ ] A rollback deployment exists, targets V2, and `Succeeded`.
- [ ] Deployment IDs captured for both.
- [ ] Measurement CSV contains only `2.0.0` — 3.0.0 never served traffic.
- [ ] Any failed probes during the attempt are correlated with ALB target health
      and the deployment event timeline, not assumed to be downtime.
- [ ] Cleanup revert merged; `deployment/scripts/validate.sh` matches V2.

## 13. Continuous availability evidence

- [ ] **One continuous run per release**, started **before the approval is
granted** and left running through the build, the traffic switch and the
stabilisation period afterwards. Supplemental `-before` / `-after` runs are
useful context but must **not** be presented as a substitute for the continuous
deployment-window recording.
- [ ] For V3 the continuous run covers the failure, the rollback and the
stabilisation period after rollback — not just the moment `ValidateService`
returns non-zero.
- [ ] Health and version metrics are reported separately.
- [ ] The report states that the success percentage covers only the samples sent
      and does not prove continuity between samples.
- [ ] Every failure is described as a **failed client probe** until it has been
      correlated with AWS evidence (ALB `TargetResponseTime` /
      `UnHealthyHostCount`, target health history, deployment events). A probe
      that timed out is a client-side observation, not proof that production was
      down for every user.
- [ ] The report does not claim that zero observed failures means zero downtime.
      It means no sample failed; an outage shorter than the sampling cadence can
      fall entirely between probes.
- [x] The measurement tool itself is verified against a mock server covering
      healthy, version change, 503, malformed JSON, timeout, connection refused
      and Ctrl+C (`scripts/README.md`).

## 14. CloudWatch logs, alarms and SNS evidence

- [ ] CodeBuild logs appear in `/releaseguard/prod/codebuild` (Member 1 owns the
      group and its retention).
- [ ] Application logs appear in `/releaseguard/prod/application` via the
      CloudWatch agent reading `/var/log/releaseguard/application.log`.
- [ ] At least one alarm is shown in `ALARM` and in `OK` state.
- [ ] The SNS approval notification is delivered (if `approval_sns_topic_arn` is
      supplied).
- [x] The module wires the log group name into `logs_config` without creating the
      group, and omits `notification_arn` entirely when no topic is supplied.

## 15. Cost and cleanup

- [ ] Resources that bill by the hour are inventoried (ALB, NAT, EC2, CodeBuild
      minutes, artifact storage).
- [ ] A teardown order is written down: pipeline → CodeDeploy → ASG → ALB →
      Terraform destroy of Member 1's stack.
- [ ] Deployment records and CSV evidence are exported **before** teardown.
- [ ] Nothing is left running after the demonstration.

## 16. Demo video evidence

- [ ] Screen recording covers: dashboard, `/health`, `/version`, pipeline
      execution, approval gate, V2 switch, V3 failure, rollback, final state.
- [ ] The recording shows the version changing on screen, not only in a terminal.
- [ ] Deployment IDs and the measurement summary are legible in the video.
- [ ] The recording states which parts are live AWS and which are local
      verification.

---

## Summary of state when this checklist was written

> This table is the **pre-deployment snapshot**, kept unchanged. It is not the current state:
> V1, V2 and V3 have since been deployed, V3 failed twice, and the automatic rollback was
> observed. Final outcomes are in § 0 above and in [`DEMO-EVIDENCE.md`](DEMO-EVIDENCE.md).

| Area | Local | AWS |
| --- | --- | --- |
| V1.0.0 production | — | served from corrected artifact `d9f3f28` (reported) |
| P0 closure (`d-207QKN66M`) | fix + gate verified | awaiting Member 1 redeployment evidence |
| Application (28 tests, audit, Trivy) | verified | build gate pending |
| Deployment bundle + artifact | verified | real ZIP inspection pending (§6) |
| Pipeline Terraform module | `validate` passed | pending `plan`/`apply` |
| Availability tooling | verified against mock | V1 baseline recorded (§1.1); correlation pending |
| V2 / V3 releases | planned only | not started |
| Automatic rollback | not demonstrable locally | not demonstrated |
