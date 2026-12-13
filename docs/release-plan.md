# ReleaseGuard UC03 — V2 and V3 release plan

> **Historical plan — status superseded.** This document was written before V2 and V3
> existed, and it is kept as the design record for the release sequence. The work it
> plans has since been carried out on AWS: V1, V2 and V3 were all built and deployed,
> the deliberate failure was moved from `ValidateService` to `AfterAllowTraffic`, and
> CodeDeploy performed a real automatic rollback (`d-0KF5GU17M` → `d-BQR4WRUW9`).
> Read the statements below as *the plan*, not as the current state. Verified results:
> [`docs/DEMO-EVIDENCE.md`](DEMO-EVIDENCE.md). Current overview: [`README.md`](../README.md).

| Release | Version | State when planned | Final outcome |
| --- | --- | --- | --- |
| V1 | 1.0.0 | Publicly accessible from artifact `d9f3f28` (reported by Member 1) | **Released** — deployment `d-1KZ8HYGW9` succeeded; V1 served production |
| V2 | 2.0.0 | **Planned** — §2. Not implemented. | **Released** — deployment `d-TWOC5SX6M` succeeded; traffic moved 1.0.0 → 2.0.0 |
| V3 | 3.0.0 | **Planned** — §3. Automatic rollback a design assumption until §3.6 was satisfied by real AWS evidence. | **Built and deployed twice.** `d-8UDPWNZ6M` failed in `ValidateService` — pre-traffic containment, no rollback deployment. `d-0KF5GU17M` failed in `AfterAllowTraffic` — CodeDeploy created rollback `d-BQR4WRUW9` (`codeDeployRollback`, `Succeeded`, ≈ 2 min 22 s) |

V2 and V3 were separate, reviewed feature branches (`release/v2`, `release/v3`), and both
were merged. Statements in the sections below that the AWS runs have superseded are
marked inline; the original text is preserved rather than deleted, because how the design
changed — especially the move from `ValidateService` to `AfterAllowTraffic` — is part of
the record.

Related documents: `deployment/README.md` (deployment contract), `scripts/README.md`
(availability measurement), `docs/integration-checklist.md` (evidence checklist).

---

## 1. Why two more releases exist

The blue-green claim in UC03 is only demonstrable if the pipeline carries two
*distinguishable, meaningful* revisions and then one revision that fails at
deployment time:

| Release | Version | Purpose | Outcome |
| --- | --- | --- | --- |
| V1 | 1.0.0 | Baseline: event dashboard, filters, details, health/version APIs. | Released and publicly accessible (artifact from `d9f3f28`); P0 closure pending Member 1 evidence. |
| V2 | 2.0.0 | Known-good change: visibly different UI, proves a real release moved traffic. | **Planned outcome:** once released, V2 becomes the rollback target that V3 is rolled back to. *(Historical: V2 was released as `d-TWOC5SX6M` and did become the revision the rollback restored.)* |
| V3 | 3.0.0 | Deliberately failing revision: proves the validation gate and automatic rollback. | Must **not** reach production traffic. |

V2 proves *a release works*. V3 proves *a bad release is caught*. Without V2
there is nothing safe to roll back to; without V3 there is no evidence that the
gate works at all.

---

## 2. V2 — release 2.0.0 (planned, not implemented)

### 2.1 Scope

The V2 change must be small, self-contained and **immediately visible in the
browser**, so a screenshot before and after a deployment is unambiguous proof
that traffic moved to the new revision.

Planned change (frontend only):

- A release banner strip under the CampusEvents header showing the running
  version, e.g. `Release 2.0.0 — improved event cards`, rendered from the
  existing `/version` call.
- Slightly restyled event cards (accent border and category chip) so the
  difference survives a lossy screen recording.
- No new routes, no new dependencies, no new endpoints, no data changes.

Explicitly **out of scope for V2** (these are future work, not this release):
event search, a registration interface, authentication, any database, any new
framework or CDN asset.

### 2.2 Invariants that must not change

| Invariant | Where it lives | V2 rule |
| --- | --- | --- |
| Stateless application | `application/src/**` | No server-side session, no instance-local state, no files written at runtime. |
| Health endpoint | `GET /health` → `200 {"status":"healthy"}`, no external dependency | Unchanged contract; it is the ALB target-group check. |
| Version endpoint | `GET /version` reads `application/package.json` | Unchanged contract; the single source of the release number. |
| Deployment contract | `/opt/uc03-app`, user `releaseguard`, `releaseguard.service`, port `8080`, host `0.0.0.0`, `NODE_ENV=production`, `LOG_LEVEL=info` | Unchanged. V2 must not touch `appspec.yml`, the systemd unit or the hook scripts. |
| Deployment hooks | `deployment/scripts/*.sh` | Unchanged. A V2 that needs a hook change is out of scope. |
| Artifact shape | `appspec.yml` at archive root, `application/**` + `deployment/**` | Unchanged. |

### 2.3 Version bump (both files, one commit)

`package.json` and `package-lock.json` must be bumped **together**, because the
lockfile repeats the root version in two places (`version` and
`packages[""].version`). A lockfile that disagrees with `package.json` is a
review defect and would make `npm ci` and the release manifest disagree.

```bash
cd application
npm version 2.0.0 --no-git-tag-version    # updates package.json + package-lock.json
grep -n '"version"' package.json | head -1
grep -n '"version"' package-lock.json | head -3
```

Verification after the bump:

```bash
cd application
npm ci && npm test          # all tests must still pass
npm audit --audit-level=high
node -p "require('./package.json').version"   # 2.0.0
```

### 2.4 Tests must stay version-independent

The suite already derives the expected release from `package.json` rather than
hardcoding `1.0.0`, so a version bump must **not** require a single test edit.
If any test needs editing for V2, that is a bug in the test, not in the release:
fix the test to read the version from `package.json`, do not special-case 2.0.0.

The same rule applies to the artifact verifier: `deployment/scripts/verify_artifact.sh`
compares `release-manifest.json` against `application/package.json`, so it
follows the bump automatically.

### 2.5 Branch and review workflow

1. Branch from `main` after V1 is confirmed live: `feature/release-v2`.
2. Commit the UI change and the version bump (one commit, so the version and the
   change are inseparable in history).
3. Open a pull request against `main`. The PR must show: `npm test` output,
   `npm audit` output, and a before/after screenshot.
4. Master Chat reviews the actual GitHub source, not a summary.
5. Merge only after **both** of these are true:
   - V1 is confirmed healthy in production.
   - The blue-green pipeline itself is authorized as ready (CodeConnections
     AVAILABLE, first build green, manual approval working, rollback verified).

No V2 merge before that authorization. A merged V2 that the pipeline cannot
deploy is worse than no V2: it produces a source revision nobody can release.

### 2.6 Measurement plan around the V2 deployment

Availability must be **continuously** recorded across the deployment, not
sampled either side of it. Start one run before the approval and leave it running
through the build, the traffic switch and the stabilisation period afterwards.

| Phase | Label | When | Expected |
| --- | --- | --- | --- |
| Continuous (authoritative) | `v2-deploy` | **Before** the approval is granted, until the service has been stable for several minutes after the switch | A version transition `1.0.0` → `2.0.0`, with the health column showing what actually happened during the switch |
| Before (supplemental) | `v2-before` | A separate ≥ 5 min run earlier | `1.0.0` in every row |
| After (supplemental) | `v2-after` | A separate ≥ 5 min run afterwards | `2.0.0` in every row |

```bash
# Authoritative: start this BEFORE approving, stop it only after stabilisation.
python scripts/measure_availability.py --label v2-deploy

# Supplemental context only - never a substitute for the continuous run.
python scripts/measure_availability.py --duration 600 --label v2-before
python scripts/measure_availability.py --duration 600 --label v2-after
```

The `v2-before` and `v2-after` runs are useful for comparing steady states. They
**must not replace** the continuous deployment-window recording: a gap across the
switch is exactly where an outage would hide, and two clean runs either side of a
hole prove nothing about the hole.

The version column is the evidence that blue-green actually switched revisions;
the health column is the evidence about what clients observed while it did.

**Reading failures correctly.** A failed client probe is a failed *probe*, not
automatically confirmed production downtime. Before any failure is described as an
outage it must be correlated with AWS evidence: ALB `TargetResponseTime` and
`UnHealthyHostCount`, target-group health history, and the CodeDeploy deployment
event timeline. The V1 baseline (§1.1 of `docs/integration-checklist.md`) is the
precedent: 7 of 203 health probes timed out with no 5xx responses, and the cause
is still unconfirmed.

Conversely, zero failed probes does **not** prove zero downtime. At a 1-second
cadence an outage shorter than a second can fall entirely between samples. Report
what was sampled and what was not; do not extrapolate from an absence of failures
to a guarantee of continuous availability.

---

## 3. V3 — controlled deployment failure (planned, not implemented)

### 3.1 What V3 is and is not

V3 is a **deployment-stage** failure, not a build-stage failure.

| | Build-stage failure | Deployment-stage failure (V3) |
| --- | --- | --- |
| Where it fails | CodeBuild, before an artifact exists | CodeDeploy `AfterAllowTraffic`, after the artifact is built and installed and the replacement instance is registered with the target group |
| Pipeline result | Build stage fails, Deploy stage never runs | Build succeeds, approval granted, Deploy fails |
| Proves | The pipeline blocks a broken build | **The validation gate and automatic rollback work** |

A failed build is **not** evidence of CodeDeploy automatic rollback. Only the
second row demonstrates it.

### 3.2 Design constraints

- Version 3.0.0, built from V2's code plus the deliberate fault.
- The application itself stays valid: `npm test`, `npm audit` and the Trivy scans
  must all pass, so the failure cannot be confused with a broken build.
- The failure is deterministic — it must fail every time, not intermittently.
- It occurs in `AfterAllowTraffic`, which CodeDeploy runs **after** the replacement
  instance is registered with the target group — i.e. after traffic rerouting has
  started — so a failure there requires an automatic rollback rather than a
  pre-traffic containment. (Documented CodeDeploy ordering for EC2/On-Premises
  blue-green; confirm it against the actual deployment event timeline — see
  §3.7.)
- No AWS sabotage: no IAM changes, no security-group edits, no ALB or ASG
  changes, no CodeDeploy configuration changes.
- The change is a single, clearly marked block that is trivially revertible.

### 3.3 The temporary change

One block at the **end** of `deployment/scripts/validate.sh`, after the health,
version and homepage checks have already passed. Placing it last is deliberate:
the deployment log then shows the application *was* healthy and that the failure
is the deliberate gate, not a broken app.

```bash
# ---------------------------------------------------------------------------
# TEMPORARY — V3 DEMONSTRATION ONLY. Remove in the V3 cleanup commit.
# Fails ValidateService for revision 3.0.0 only, after every real check above
# has passed, so CodeDeploy must roll back to the known-good V2 revision.
# ---------------------------------------------------------------------------
DEPLOYED_VERSION="$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "${APP_DIR}/package.json" | head -n 1)"
if [ "${DEPLOYED_VERSION}" = "3.0.0" ]; then
  fail "V3 demonstration: deliberate ValidateService failure for revision ${DEPLOYED_VERSION}"
fi
```

Why this shape:

- It keys on the **deployed** version, so it cannot fire for V1 or V2, and a
  rollback to V2 (which uses V2's own bundle) does not contain the block at all.
- It reuses the existing `fail()` helper, so the exit status, log format and
  CodeDeploy hook failure are exactly the production path.
- It is ~6 lines and one `if` block: the cleanup diff is a pure revert.

**Superseded by §3.7 (M2.16).** This block has been removed from
`deployment/scripts/validate.sh`, and the deliberate failure now lives in
`deployment/scripts/after_allow_traffic.sh`: a failure in `ValidateService`
happens before traffic rerouting, so CodeDeploy reports that no rollback was
needed and no rollback deployment is created.

### 3.4 Preconditions before starting the demonstration

- [ ] V2 (2.0.0) is deployed and healthy in production; `/version` reports `2.0.0`.
- [ ] The CodeDeploy deployment group has automatic rollback on deployment
      failure enabled (**Member 1 owns this setting**). Verified, not assumed.
- [ ] The previous successful deployment (V2) is recorded, so rollback has a
      known-good target.
- [ ] The V3 branch is built and its artifact verified locally.
- [ ] A baseline measurement run (`v3-before`) is recording against the ALB.
- [ ] Somebody is watching the pipeline console and the measurement terminal at
      the same time.

If automatic rollback is **not** confirmed enabled, do not run V3. A failed
deployment with rollback disabled leaves the deployment group in a failed state
and produces no rollback evidence.

### 3.5 Demonstration sequence

The order is deliberate. Both earlier stages must be **green** before anything is
approved — that is what makes this a deployment-stage failure — and the
measurement must already be recording before the approval is granted, so the
switch itself is covered rather than only its aftermath.

1. **Source stage succeeds** — the branch is fetched through CodeConnections.
2. **Build stage succeeds** — `npm test`, `npm audit`, both Trivy scans and the
   AppSpec regression harness pass, and `BuildArtifact` is produced. If the build
   is not green, stop: a failed build proves nothing about automatic rollback.
3. **Start the continuous measurement** — `measure_availability.py --label
   v3-during` against the ALB — *before* any approval, and leave it running
   through the failure, the rollback and the stabilisation period afterwards. One
   continuous run; do not stop it at the failure and restart it later.
4. **Grant the production approval** in the `ProductionApproval` stage, only once
   the demonstration is authorised and step 3 is confirmed recording.
5. **Observe the controlled deployment failure** — `AfterAllowTraffic` fails on
   the replacement instances, after they are registered with the target group and
   traffic rerouting has started (§3.7).
6. **Observe the automatic rollback and its stabilisation** — record from the
   CodeDeploy console / API:
   - the failed deployment ID,
   - its status (`Failed`),
   - the automatic rollback deployment ID and its status (`Succeeded`),
   - the event timeline, including that traffic shift to V3 never completed.
7. Confirm the ALB still serves the application, `/version` still reports
   `2.0.0`, and let the run continue until the service is stable again.
8. Stop the measurement and save the CSV.

The V3 recording must cover three things in one file: the failed deployment, the
rollback, and the period after rollback settled. Stopping at the failure would
leave the recovery unmeasured, which is the half of the demonstration that
matters most.

Useful captures (operator run, requires AWS credentials — not run by the agent):

```bash
aws deploy get-deployment --deployment-id <failed-id>     --region ap-south-1
aws deploy get-deployment --deployment-id <rollback-id>   --region ap-south-1
aws deploy list-deployment-instances --deployment-id <failed-id> --region ap-south-1
```

### 3.6 What must be proven, and what is still an assumption

**Outcome, recorded after the AWS runs.** Every item below was observed on the real account:
`d-8UDPWNZ6M` failed pre-traffic and produced no rollback deployment; `d-0KF5GU17M` failed
post-traffic and CodeDeploy created rollback `d-BQR4WRUW9` (creator `codeDeployRollback`,
status `Succeeded`); 3.0.0 responses were confined to the shift window (47 of 110 probes) and
production returned to 2.0.0 for the 574 probes that followed; both alarms stayed `OK`. The
list is kept in its original form because it is the acceptance criteria that were used —
see [`docs/DEMO-EVIDENCE.md`](DEMO-EVIDENCE.md).

Proven only with real AWS evidence (pending at the time of writing):

- the failed deployment is recorded as `Failed`;
- a rollback deployment exists, targets the V2 revision, and `Succeeded`;
- how much 3.0.0 traffic was actually served before the rollback finished. With
  the corrected design a brief 3.0.0 or mixed 2.0.0/3.0.0 response is possible,
  so the measurement CSV may contain `3.0.0` rows; that is recorded as it is, not
  explained away (§3.7);
- ALB health stayed green during the attempt.

**Assumption to verify, not assert:** the first V3 attempt failed in
`ValidateService` and CodeDeploy reported that automatic rollback was not needed
because traffic rerouting had not started. That is a valid **pre-traffic
containment** — no production request reached V3 — but it produced no rollback
deployment, so it does not demonstrate automatic rollback. The corrected design
(§3.7) moves the failure to `AfterAllowTraffic`, and its claim must be supported
by the AWS lifecycle records, not by the fact that the service stayed up.

Do not state that rollback "works" until the rollback deployment ID and its
`Succeeded` status have been observed.

### 3.7 Corrected post-traffic failure (M2.16)

The first V3 attempt failed in `ValidateService`. CodeDeploy recorded the
deployment as failed, but reported that automatic rollback was **not necessary**
because traffic rerouting had not started. That result is a valid containment
outcome — no production request ever reached V3 — but it is not evidence that
automatic rollback works: no rollback deployment was created, so nothing was
rolled back.

A rollback can only be demonstrated by failing **after** traffic rerouting has
started, so the deliberate failure moved out of `ValidateService`:

| Event | Runs | Traffic state | A failure here means |
| --- | --- | --- | --- |
| `ValidateService` | before target-group registration | nothing shifted yet | pre-traffic containment; no rollback needed |
| `AllowTraffic` | agent registers the replacement instance | rerouting starts | (agent-run, cannot be overridden) |
| `AfterAllowTraffic` | after that registration | instance is receiving traffic | post-traffic failure; CodeDeploy must roll back |

`deployment/scripts/validate.sh` is back to normal validation only, so a healthy
3.0.0 instance passes it. `deployment/scripts/after_allow_traffic.sh` reads the
installed release version from `/opt/uc03-app/package.json` and fails for 3.0.0
with `V3 demonstration: deliberate AfterAllowTraffic failure for revision
3.0.0`; every other version exits 0, and a missing or unreadable `package.json`
produces its own release-identity diagnostic instead of the deliberate one. The
check is keyed on the version, so it fires on **every** 3.0.0 replacement
instance that reaches the hook, not only on the last one. The hook stops nothing,
changes no target registration and calls no AWS API.

Blue-green specifics to verify in AWS rather than assume:

- The deployment group is EC2/On-Premises blue-green with `OneAtATime`, so
  traffic is rerouted one instance at a time.
- AWS documents an exception: if registration fails on the **last** instance, the
  deployment can end without a traffic reroute. Whether this deployment produced
  a rollback is therefore a property of the actual deployment records, not
  something inferred from the hook's exit code.
- Temporary 3.0.0 responses, or mixed 2.0.0/3.0.0 responses while the reroute is
  in progress, are **possible**. The demonstration records what was served; it
  does not claim no V3 request was ever answered.
- Automatic rollback is verified by a separate rollback deployment ID with status
  `Succeeded`, plus the lifecycle event records — not by the failed deployment
  alone.
- After the rollback, V2 health (`/health`), version (`/version` = 2.0.0) and
  target-group health must be confirmed directly.
- The availability CSV is a **sample**. It cannot prove zero downtime and cannot
  prove every request succeeded; an absence of failed samples is reported as
  exactly that.

References (EC2/On-Premises semantics, not ECS or Lambda):

- AppSpec lifecycle hooks —
  <https://docs.aws.amazon.com/codedeploy/latest/userguide/reference-appspec-file-structure-hooks.html>
- Deployment configurations (`OneAtATime`, blue/green) —
  <https://docs.aws.amazon.com/codedeploy/latest/userguide/deployment-configurations.html>
- Rollback and redeploy —
  <https://docs.aws.amazon.com/codedeploy/latest/userguide/deployments-rollback-and-redeploy.html>
- Blue-green deployment groups —
  <https://docs.aws.amazon.com/codedeploy/latest/userguide/deployment-groups-create-blue-green.html>

### 3.8 Cleanup

- A single revert commit removing the deliberate failure: the `AfterAllowTraffic`
  hook entry from `appspec.yml`, `deployment/scripts/after_allow_traffic.sh`, and
  the artifact-contract references to it (`verify_artifact.sh`,
  `package_artifact.sh`, the AppSpec regression suite, the hook harness). Reviewed
  as a PR on the same V3 branch.
- Do **not** delete the V3 deployment records: they are the evidence.
- After cleanup, the branch must differ from V2 only by the version number.
- Keep the V3 version number in history; the next real release is V4 (or V2.1),
  not a reused 3.0.0.

---

## 4. Sequence of the whole demonstration

| # | Step | Evidence produced |
| --- | --- | --- |
| 1 | V1 live, baseline measured | `v1-baseline` CSV, `/version` = 1.0.0 |
| 2 | V2 PR reviewed and merged | PR with tests, audit, screenshots |
| 3 | V2 approved at the manual gate and deployed | `v2-during` CSV showing 1.0.0 → 2.0.0 with no failed health probes |
| 4 | V2 confirmed healthy | `v2-after` CSV, `/version` = 2.0.0 |
| 5 | V3 PR reviewed and merged | PR showing tests still green |
| 6 | V3 source and build succeed; approved; `AfterAllowTraffic` fails after registration; rollback runs | failed + rollback deployment IDs, lifecycle records, `v3-during` CSV recording whatever was served (§3.7) |
| 7 | V3 fault reverted and reviewed | revert PR, clean `git diff` |
| 8 | Final state | `/version` = 2.0.0, availability CSV, CloudWatch logs |

Steps 3, 4 and 6 each need a **continuous** measurement spanning the event, not
two runs either side of it. Failures seen in those runs are correlated with AWS
metrics and the deployment timeline before they are described as downtime, and an
absence of failures is reported as "no sample failed", never as proof of
uninterrupted availability.

---

## 5. Non-goals

- No V2 or V3 code is written in this milestone.
- No Terraform changes: the pipeline, CodeBuild project and deployment group
  already exist as configuration and must not be modified for the demonstration.
- No infrastructure sabotage as a failure mechanism.
- No reuse of the same version number for two different revisions.
