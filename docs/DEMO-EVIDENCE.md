# ReleaseGuard UC03 — Deployment Evidence

Verified results from the real AWS account (`398915901504`, `ap-south-1`). Every identifier below is a
recorded AWS identifier; every measurement is either read from the retained monitoring CSV or quoted
from the team's deployment records. **Where evidence is not available, this document says so instead of
filling the gap.**

No screenshots are stored in this repository. Where a visual capture would normally appear, the
corresponding console link is given so the record can be inspected live.

---

## 1. Summary

| Item | Value |
| --- | --- |
| AWS account / region | `398915901504` / `ap-south-1` |
| CodeDeploy application | `releaseguard-app` |
| Deployment group | `releaseguard-prod` |
| Pipeline | `releaseguard-pipeline` (automatic trigger on `main`) |
| Build project | `releaseguard-build` |
| Live application | <http://releaseguard-alb-1318781330.ap-south-1.elb.amazonaws.com> |
| Release in production | **2.0.0** — verified 2026-12-13T15:59:47Z (`/health` 200, `/version` 2.0.0, `/` 200) |
| Automatic rollback demonstrated | **Yes** — `d-0KF5GU17M` → `d-BQR4WRUW9` (`codeDeployRollback`, `Succeeded`) |

### Deployments

| # | Deployment ID | Release | Status | What it established |
| --- | --- | --- | --- | --- |
| 1 | [`d-1KZ8HYGW9`](https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/deployments/d-1KZ8HYGW9?region=ap-south-1) | 1.0.0 | **Succeeded** | First blue-green release; V1 serving production |
| 2 | [`d-TWOC5SX6M`](https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/deployments/d-TWOC5SX6M?region=ap-south-1) | 2.0.0 | **Succeeded** | Real traffic transition V1 → V2 |
| 3 | [`d-8UDPWNZ6M`](https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/deployments/d-8UDPWNZ6M?region=ap-south-1) | 3.0.0 | **Failed in `ValidateService`** | Pre-traffic containment: no request reached V3, **no rollback deployment created** |
| 4 | [`d-0KF5GU17M`](https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/deployments/d-0KF5GU17M?region=ap-south-1) | 3.0.0 | **Failed in `AfterAllowTraffic`** | Post-traffic failure after `ValidateService` and `AllowTraffic` both succeeded |
| 5 | [`d-BQR4WRUW9`](https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/deployments/d-BQR4WRUW9?region=ap-south-1) | 2.0.0 | **Succeeded** | Automatic rollback created by CodeDeploy; production restored to V2 |

### Pipeline executions and build

| Item | Identifier | Console |
| --- | --- | --- |
| V2 pipeline execution | `12148604-4c98-49a9-a8e3-9470ebc62377` | [pipeline view](https://ap-south-1.console.aws.amazon.com/codesuite/codepipeline/pipelines/releaseguard-pipeline/view?region=ap-south-1) |
| Corrected V3 pipeline execution | `1807ee24-5b66-4a96-b365-d7b9b40a4bc8` | [pipeline view](https://ap-south-1.console.aws.amazon.com/codesuite/codepipeline/pipelines/releaseguard-pipeline/view?region=ap-south-1) |
| Corrected V3 CodeBuild run | `releaseguard-build:88abcb5b-3583-407b-9e78-0cce8ae3c51f` | [build history](https://ap-south-1.console.aws.amazon.com/codesuite/codebuild/projects/releaseguard-build/history?region=ap-south-1) |

Console entry points used throughout this document:

- CodeDeploy application — <https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/applications/releaseguard-app?region=ap-south-1>
- Deployment group — <https://ap-south-1.console.aws.amazon.com/codesuite/codedeploy/applications/releaseguard-app/deployment-groups/releaseguard-prod?region=ap-south-1>
- CodeBuild log group — <https://ap-south-1.console.aws.amazon.com/cloudwatch/home?region=ap-south-1#logsV2:log-groups/log-group/%2Freleaseguard%2Fprod%2Fcodebuild>
- Application log group — <https://ap-south-1.console.aws.amazon.com/cloudwatch/home?region=ap-south-1#logsV2:log-groups/log-group/%2Freleaseguard%2Fprod%2Fapplication>
- CloudWatch alarms — <https://ap-south-1.console.aws.amazon.com/cloudwatch/home?region=ap-south-1#alarmsV2:>
- Artifact bucket — <https://s3.console.aws.amazon.com/s3/buckets/releaseguard-artifacts-398915901504?region=ap-south-1>
- Target groups — <https://ap-south-1.console.aws.amazon.com/ec2/home?region=ap-south-1#TargetGroups:>
- Auto Scaling groups — <https://ap-south-1.console.aws.amazon.com/ec2/home?region=ap-south-1#AutoScalingGroups:>
- SNS topic `releaseguard-alerts` — <https://ap-south-1.console.aws.amazon.com/sns/v3/home?region=ap-south-1#/topic/arn:aws:sns:ap-south-1:398915901504:releaseguard-alerts>

---

## 2. Release lineage and commit map

| Release | Application version | Source record | Notes |
| --- | --- | --- | --- |
| V1 | 1.0.0 | `docs/INTEGRATION.md` records `60b0ed5` as the V1 source commit; `docs/release-plan.md` records the serving artifact as built from `d9f3f28` (the AppSpec permission fix). | Historical records from the two members, kept as written. The exact deployed revision of `d-1KZ8HYGW9` was not re-verified while writing this document. |
| V2 | 2.0.0 | Merged via PR #5 from `release/v2` (`2249818`). | Release banner, restyled event cards, additional tests. |
| V3 (attempt 1) | 3.0.0 | `78f9023` — deliberate failure placed in `ValidateService`. | Merged via PR #6 from `release/v3` (`0e750f6`). |
| V3 (corrected) | 3.0.0 | `51d9c47` — deliberate failure moved to `AfterAllowTraffic`; merged as `b455bcc44c66ec8384cdba7b6aff87ab130e8d3e` (PR #7). | The merge commit is content-identical to the approved revision `51d9c47`. |

Pull request #7: <https://github.com/Vibhu2155/releaseguard-uc03/pull/7>

Because the source action uses `OutputArtifactFormat: CODE_ZIP`, CodeBuild resolves the **merge commit**
`b455bcc4` as the source revision — not the branch head `51d9c47`. Both carry identical content
(`git diff 51d9c47 b455bcc4` is empty), and the build manifest records `b455bcc4`.

---

## 3. V1 deployment (`d-1KZ8HYGW9`)

| Item | Value |
| --- | --- |
| Release | 1.0.0 |
| Status | Succeeded |
| Result | Both instances registered with `releaseguard-tg` and reported healthy; `/version` returned `1.0.0` |

V1 is the baseline for everything that follows: a healthy production fleet serving one revision through
one target group. Its availability baseline (recorded 2026-12-12, `v1-baseline`) was 196 of 203 health
probes successful, with all 7 failures being client-side timeouts and no HTTP 5xx observed — kept in
[docs/integration-checklist.md § 1.1](integration-checklist.md#11-v1-baseline-measurement-recorded) as
historical evidence, not restated as an availability guarantee.

---

## 4. V2 pipeline execution and build

| Item | Value |
| --- | --- |
| Pipeline execution | `12148604-4c98-49a9-a8e3-9470ebc62377` |
| Build project | `releaseguard-build` |
| Deployment | `d-TWOC5SX6M` |

The V2 execution ran the full pipeline: Source → Build (tests, `npm audit`, both Trivy scans, AppSpec
validation, artifact packaging) → **ProductionApproval** → Deploy. Approval was granted manually; the
deployment then succeeded and traffic moved from 1.0.0 to 2.0.0.

---

## 5. V2 deployment window (`d-TWOC5SX6M`)

| Item | Value |
| --- | --- |
| Deployment | `d-TWOC5SX6M` |
| Release transition | 1.0.0 → 2.0.0 |
| Observed availability | **5,463 successful requests out of 5,466 — 99.95 %** |
| Failed requests | 3 |
| Final state | `/version` = `2.0.0`, both ALB targets healthy |

The 5,463 / 5,466 figure is the recorded V2 measurement for this deployment window.

**Retained sample.** The CSVs kept locally under `scripts/evidence/` for the V2 window (run labels
`v2-bluegreen`) cover **3,006 probes** — 231 probes before the switch (all `1.0.0`) and 2,775 probes
across the switch (2,652 `1.0.0` + 123 `2.0.0`), with 3,003 successful health probes and no failed
version probe. Those files are the retained part of the wider 5,466-request window; the remainder of the
window is not retained in this repository. Both readings agree that the switch happened and that only a
small number of probes failed.

Evidence files (git-ignored by `scripts/.gitignore`, present in the working copy):

- `scripts/evidence/availability-20261213T100556Z.csv` (231 probes, `1.0.0` only)
- `scripts/evidence/availability-20261213T101055Z.csv` (2,775 probes, `1.0.0` → `2.0.0`)

---

## 6. Corrected V3 window and automatic rollback

| Item | Value |
| --- | --- |
| Pipeline execution | `1807ee24-5b66-4a96-b365-d7b9b40a4bc8` |
| CodeBuild | `releaseguard-build:88abcb5b-3583-407b-9e78-0cce8ae3c51f` |
| Merged commit | `b455bcc44c66ec8384cdba7b6aff87ab130e8d3e` (PR #7) |
| Failed deployment | `d-0KF5GU17M` |
| Automatic rollback | `d-BQR4WRUW9` |
| Rollback creator | `codeDeployRollback` |
| Rollback status | **Succeeded** |
| Rollback duration | approximately **2 min 22 s** |
| Result | Production restored to **V2.0.0**, both ALB targets healthy, public endpoints HTTP 200 |

### 6.1 Build gates (read from the CodeBuild log of `88abcb5b-…`)

| Gate | Result |
| --- | --- |
| Application tests | **28 / 28 passed**, 0 failed, 0 skipped |
| `npm audit --audit-level=high` | 0 vulnerabilities |
| Trivy vulnerability scan | Clean (no HIGH/CRITICAL findings) |
| Trivy secret scan | Clean (no committed secrets) |
| AppSpec regression suite | **23 / 23 passed** |
| Artifact verification (source, staging, zip) | 0 problems found; `appspec.yml` at archive root; hooks executable |
| Artifact inventory | 21 files |
| POST_BUILD | `Build succeeded for 3.0.0 at b455bcc4…` |

The build succeeded on purpose: this is a **deployment-stage** failure, so the artifact had to be
genuinely valid for the demonstration to mean anything.

### 6.2 Lifecycle outcome

| Hook | Result |
| --- | --- |
| `ValidateService` | **Succeeded** — the 3.0.0 application was healthy and served `/health`, `/version` and `/` |
| `AllowTraffic` | **Succeeded** — the replacement instance was registered with `releaseguard-tg` |
| `AfterAllowTraffic` | **Failed deliberately** — `V3 demonstration: deliberate AfterAllowTraffic failure for revision 3.0.0` |
| Deployment `d-0KF5GU17M` | Marked **Failed** |
| Rollback `d-BQR4WRUW9` | Created automatically by CodeDeploy, **Succeeded** |

Because the failure occurred *after* registration, this is a post-traffic failure and CodeDeploy created
a rollback deployment. That is the difference between this attempt and the earlier `ValidateService`
attempt, which produced no rollback deployment at all.

### 6.3 Observed availability during the rollback execution

Calculated from the final M2 continuous monitoring run:

| Field | Value |
| --- | --- |
| Evidence file | `scripts/evidence/availability-20261213T140400Z.csv` |
| Run label | `v3-posttraffic-rollback-final` |
| Window (UTC) | 2026-12-13T14:04:18.369Z → 2026-12-13T14:42:07.100Z |
| Duration | 2,268.7 s (≈ 37 min 49 s) |
| Probe cadence | ~1 per second |
| **Probes** | **1,664** |
| **Successful `/health` probes** | **1,664 / 1,664 — 100.00 %** |
| **Successful `/version` probes** | **1,664 / 1,664 — 100.00 %** |
| Failed probes (health or version) | **0** |
| Versions observed | `2.0.0` × 1,617 · `3.0.0` × 47 |

| Phase | Probes | Versions observed |
| --- | --- | --- |
| Pre-shift baseline (14:04:18 → 14:28:20) | 980 | `2.0.0` only |
| Traffic-shift window (14:28:20.818 → 14:30:35.099, 134.3 s) | 110 | 47 × `3.0.0` and 63 × `2.0.0`, interleaved |
| Post-rollback (14:30:36 → 14:42:07, 692 s) | 574 | `2.0.0` only, consecutively |

Reading these numbers:

- **47 of 110 probes during the shift returned `3.0.0`.** The ALB was answering from both fleets while
  the replacement instances were registered — direct evidence that traffic really reached V3, which is
  what makes the rollback a rollback rather than a containment.
- **Every `3.0.0` response was HTTP 200 and healthy** (`/health` 423.9–1000.7 ms, mean 618.1 ms). The
  3.0.0 application was not broken; only its post-traffic hook failed, by design.
- **The mixed-version window lasted 134.3 s**, consistent with the reported ≈ 2 min 22 s rollback
  execution duration.
- **After 14:30:35 no `3.0.0` response appears again**: 574 consecutive probes returned `2.0.0`.
- **Latency over the whole run**: health mean 672.6 ms, median 581.6 ms, p95 1,120.8 ms, max
  10,724.18 ms; version mean 662.8 ms, median 590.7 ms, max 3,491.49 ms. The single 10.7 s health probe
  still returned HTTP 200 — it is recorded as a slow probe, not as a failure.

**What this does not prove.** The run is a ~1 Hz client-side sample from one client. 1,664 of 1,664
probes succeeding means *no probe failed*; it is not proof that every user request succeeded, and an
outage shorter than the sampling interval could fall entirely between samples. **No zero-downtime
guarantee is claimed.**

---

## 7. Pre-traffic containment (`d-8UDPWNZ6M`) and the ManualStageRetry

| Item | Value |
| --- | --- |
| Deployment | `d-8UDPWNZ6M` |
| Release | 3.0.0 |
| Failing hook | `ValidateService` |
| Status | Failed |
| Traffic shifted | **None** — the hook runs before the replacement instance is registered |
| Rollback deployment created | **None** — CodeDeploy reported automatic rollback was not required because traffic rerouting had not started |
| Outcome | **Pre-traffic containment**, not a rollback |

The deployment was stopped while production was still entirely on V2.0.0, so nothing needed to be rolled
back. This result is documented as containment only; it is **not** evidence that automatic rollback
works, and it is never described as a rollback in this repository.

### The ManualStageRetry

After `d-8UDPWNZ6M`, the Deploy stage was retried manually — recorded by CodePipeline as a
**`ManualStageRetry`**.

- It was an **operator-initiated retry** of a pipeline stage, executed by a person.
- It was **not** a CodeDeploy action, **not** an automatic rollback, and it produced no rollback
  deployment.
- The team records it as an **unauthorised operational retry**: it re-ran a deployment that had already
  been assessed, without being part of the agreed demonstration sequence.
- The retry's own CodeDeploy deployment identifier is **not recorded** in this document. Only the fact
  that a `ManualStageRetry` occurred is documented; no identifier is invented for it.

The corrected post-traffic failure (`d-0KF5GU17M` → `d-BQR4WRUW9`) is the only automatic rollback
evidence in this project.

---

## 8. Failed replacement fleet cleanup (Master Review #39)

| Item | Value |
| --- | --- |
| Authorisation | **Master Review #39** |
| Action | Removed the unused V3 replacement fleet left behind by the failed deployment |
| Left in place | The rollback and failed deployment records (they are the evidence) |
| Final state | One fleet, two healthy ALB targets, `/version` = `2.0.0`, `/health` = `200`, `/` = `200` |

The cleanup removed compute that no longer served traffic. It changed no application code, no Terraform
resource and no deployment record.

---

## 9. Evidence that is unavailable

Marked explicitly rather than substituted:

| Evidence | Status | Why |
| --- | --- | --- |
| Screenshots of the pipeline, CodeDeploy console or dashboard | **Unavailable** | No screenshots are stored in this repository. The console links above are the substitute; the records can be inspected live. |
| Delivered SNS notification | **Unavailable** | The topic, its policy, both alarm actions and the CodeDeploy trigger exist in Terraform, but no subscription is declared there and no delivered message is recorded. Notification *configuration* is evidenced; notification *delivery* is not. |
| CloudWatch alarm state history export | **Unavailable** | Both alarms were observed in state `OK` around the deployment through the AWS CLI, but no alarm-history export is committed to the repository. |
| Exact timestamps for `d-1KZ8HYGW9` and `d-TWOC5SX6M` | **Unavailable** | The deployment identifiers are recorded; their start/end timestamps are not reproduced here. Open the deployment link for the authoritative timeline. |
| Identifier of the `ManualStageRetry` deployment | **Unavailable** | Only the retry event itself is recorded — see § 7. |
| Full 5,466-request CSV for the V2 window | **Unavailable locally** | Only the 3,006-probe portion is retained in `scripts/evidence/` (§ 5). |
| Direct byte-level download of `BuildArtifact` | **Blocked at the time** | `s3:GetObject` on the pipeline artifact prefix returned 403 for the member-2 role. Artifact identity was cross-checked instead through the CodeBuild-reported checksum and the manifest printed in the build log. |
| Availability measurement for the V1 deployment itself | **Unavailable** | V1 predates the continuous measurement runs. The `v1-baseline` run was taken after V1 was serving. |

---

## 10. How the availability figures were calculated

Source: `scripts/measure_availability.py`, which issues a `/health` and a `/version` request per
interval, appends one CSV row per probe, and writes the run to `scripts/evidence/`.

Each row carries `run_label`, `timestamp_utc`, `probe`, the health status/latency/ok flag, and the
version status/latency/value/ok flag. The figures in this document were recomputed directly from the
CSV columns:

- **Probes** = number of data rows in the run.
- **Successful `/health`** = rows where `health_ok` is true.
- **Successful `/version`** = rows where `version_ok` is true.
- **Version distribution** = count of distinct values in the `version` column (empty where the probe
  failed).
- **Phase boundaries** = the first and last row whose `version` is `3.0.0`, and the row counts either
  side of them.
- **Latency statistics** = min / mean / median / p95 / max over the `health_latency_ms` and
  `version_latency_ms` columns of successful probes.

Reproduce the corrected-V3 figures with:

```bash
python3 - <<'PY'
import csv
rows = list(csv.DictReader(open('scripts/evidence/availability-20261213T140400Z.csv', newline='')))
ok = lambda r, k: r[k].strip().lower() == 'true'
print('probes        :', len(rows))
print('health ok     :', sum(ok(r, 'health_ok') for r in rows))
print('version ok    :', sum(ok(r, 'version_ok') for r in rows))
print('3.0.0 samples :', sum(r['version'] == '3.0.0' for r in rows))
print('2.0.0 samples :', sum(r['version'] == '2.0.0' for r in rows))
PY
```

The evidence CSVs are git-ignored (`scripts/.gitignore`) because they are demo artefacts rather than
source. A fresh clone will not contain them; the numbers above are the retained record.
