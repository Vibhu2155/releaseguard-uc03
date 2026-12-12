# ReleaseGuard UC03 — V2 and V3 release plan

Status: **plan only.** Nothing in this document is implemented. V1 (CampusEvents
1.0.0) remains the current and only released revision. V2 and V3 are separate,
reviewed feature branches; neither is merged.

Related documents: `deployment/README.md` (deployment contract), `scripts/README.md`
(availability measurement), `docs/integration-checklist.md` (evidence checklist).

---

## 1. Why two more releases exist

The blue-green claim in UC03 is only demonstrable if the pipeline carries two
*distinguishable, meaningful* revisions and then one revision that fails at
deployment time:

| Release | Version | Purpose | Outcome |
| --- | --- | --- | --- |
| V1 | 1.0.0 | Baseline: event dashboard, filters, details, health/version APIs. | Released, currently in production. |
| V2 | 2.0.0 | Known-good change: visibly different UI, proves a real release moved traffic. | Released, becomes the rollback target. |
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

Run `scripts/measure_availability.py` against the ALB in three phases, with
distinct labels so the CSVs can be compared afterwards:

| Phase | Label | When | Expected |
| --- | --- | --- | --- |
| Before | `v2-before` | ≥ 5 minutes before the approval is granted | `1.0.0` in every row, health ~100 % |
| During | `v2-during` | Started just before approving, run through the whole deployment | A version transition `1.0.0` → `2.0.0`; **zero** failed health probes is the goal, and any failure is real evidence of downtime |
| After | `v2-after` | ≥ 5 minutes after the deployment succeeds | `2.0.0` in every row, health ~100 % |

```bash
python scripts/measure_availability.py --duration 600 --label v2-before
python scripts/measure_availability.py --duration 900 --label v2-during   # start before approving
python scripts/measure_availability.py --duration 600 --label v2-after
```

The version column is the evidence that blue-green actually switched revisions;
the health column is the evidence that it did so without an outage. Report both,
and state plainly that a 1-second sampling interval cannot prove continuity
between samples.

---

## 3. V3 — controlled deployment failure (planned, not implemented)

### 3.1 What V3 is and is not

V3 is a **deployment-stage** failure, not a build-stage failure.

| | Build-stage failure | Deployment-stage failure (V3) |
| --- | --- | --- |
| Where it fails | CodeBuild, before an artifact exists | CodeDeploy `ValidateService`, after the artifact is built and installed on the replacement instances |
| Pipeline result | Build stage fails, Deploy stage never runs | Build succeeds, approval granted, Deploy fails |
| Proves | The pipeline blocks a broken build | **The validation gate and automatic rollback work** |

A failed build is **not** evidence of CodeDeploy automatic rollback. Only the
second row demonstrates it.

### 3.2 Design constraints

- Version 3.0.0, built from V2's code plus the deliberate fault.
- The application itself stays valid: `npm test`, `npm audit` and the Trivy scans
  must all pass, so the failure cannot be confused with a broken build.
- The failure is deterministic — it must fail every time, not intermittently.
- It occurs in `ValidateService`, which CodeDeploy runs **after** the replacement
  instances are installed and started and **before** production traffic is
  shifted to them. (Documented CodeDeploy ordering; confirm it against the actual
  deployment event timeline — see §3.6.)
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

1. Start `measure_availability.py --label v3-during` against the ALB.
2. Approve the V3 deployment in the `ProductionApproval` stage.
3. Observe the Build stage succeed (green) — this is what separates V3 from a
   build failure.
4. Observe `ValidateService` fail on the replacement instances.
5. Record from the CodeDeploy console / API:
   - the failed deployment ID,
   - its status (`Failed`),
   - the automatic rollback deployment ID and its status (`Succeeded`),
   - the event timeline, including that traffic shift to V3 never completed.
6. Confirm the ALB still serves the application and `/version` still reports
   `2.0.0`.
7. Stop the measurement and save the CSV.

Useful captures (operator run, requires AWS credentials — not run by the agent):

```bash
aws deploy get-deployment --deployment-id <failed-id>     --region ap-south-1
aws deploy get-deployment --deployment-id <rollback-id>   --region ap-south-1
aws deploy list-deployment-instances --deployment-id <failed-id> --region ap-south-1
```

### 3.6 What must be proven, and what is still an assumption

Proven only with real AWS evidence (pending):

- the failed deployment is recorded as `Failed`;
- a rollback deployment exists, targets the V2 revision, and `Succeeded`;
- production traffic never served 3.0.0 (the measurement CSV shows `2.0.0`
  throughout, with no `3.0.0` rows);
- ALB health stayed green during the attempt.

**Assumption to verify, not assert:** that the traffic shift is skipped entirely
because `ValidateService` fails on the replacement fleet. CodeDeploy's documented
behaviour is that the hook runs before the replacement fleet receives production
traffic, but the actual event timeline must be read from the deployment events
before this is claimed as demonstrated. If the timeline shows any traffic shift
before the failure, say so and adjust the V3 design rather than the narrative.

Do not state that rollback "works" until the rollback deployment ID and its
`Succeeded` status have been observed.

### 3.7 Cleanup

- A single revert commit removing the temporary block from
  `deployment/scripts/validate.sh`, on the same V3 branch, reviewed as a PR.
- Do **not** delete the V3 deployment records: they are the evidence.
- After cleanup, the branch must be indistinguishable from V2 except for the
  version number. Confirm with `git diff main -- deployment/scripts/validate.sh`
  being empty.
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
| 6 | V3 approved; ValidateService fails; rollback runs | failed + rollback deployment IDs, `v3-during` CSV showing only 2.0.0 |
| 7 | V3 fault reverted and reviewed | revert PR, clean `git diff` |
| 8 | Final state | `/version` = 2.0.0, availability CSV, CloudWatch logs |

---

## 5. Non-goals

- No V2 or V3 code is written in this milestone.
- No Terraform changes: the pipeline, CodeBuild project and deployment group
  already exist as configuration and must not be modified for the demonstration.
- No infrastructure sabotage as a failure mechanism.
- No reuse of the same version number for two different revisions.
