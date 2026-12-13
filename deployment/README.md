# ReleaseGuard UC03 — Deployment Bundle

Everything needed to build, package and deploy **CampusEvents** to EC2 through
CodeBuild + CodeDeploy (blue/green). Owner: Member 2 (`feature/application-cicd`).

```
buildspec.yml                     CodeBuild: test, scan, package the artifact
appspec.yml                       CodeDeploy: file mappings + lifecycle hooks
deployment/
  scripts/                        lifecycle hooks (root) + local packaging tools
  systemd/releaseguard.service    the unit that runs the application
  ci/install_trivy.sh             pinned Trivy installer used by the build
```

> **Status: executed on AWS.** This bundle was validated locally (syntax, structure,
> artifact contents, unit parsing, application behaviour) and has since run on real
> EC2 through CodeBuild and CodeDeploy: the build produced a 21-file artifact,
> `d-TWOC5SX6M` deployed release 2.0.0 successfully, `d-0KF5GU17M` failed in the
> deliberate `AfterAllowTraffic` hook, and CodeDeploy rolled back automatically
> (`d-BQR4WRUW9`). Verified results:
> [`docs/DEMO-EVIDENCE.md`](../docs/DEMO-EVIDENCE.md).
>
> **Historical status (pre-deployment record):** everything here was validated
> locally, and **nothing in this bundle had been executed on AWS**. CodeBuild,
> CodeDeploy, EC2 and systemd-on-EC2 are not available on the developer machine, so
> a successful local check does **not** prove a successful AWS deployment. The gaps
> that note listed are kept under
> [What is not verified](#what-is-not-verified) with their current status.

---

## 1. Deployment contract

The Master Chat approved configuration this bundle implements. It was a **proposal** until
Member 1 confirmed the infrastructure side; the AWS deployments below confirm it in practice — the
hooks ran against the paths, user, port and log group in this table, and `ValidateService` checks the
version reported by `/version` against the installed `package.json` on every release.

| Item | Value |
| --- | --- |
| OS / architecture | Amazon Linux 2023, x86_64 |
| Node.js | 22.x LTS, installed system-wide |
| Service user / group | `releaseguard` / `releaseguard` (system account, `nologin`) |
| systemd unit | `releaseguard.service` |
| Application root | `/opt/uc03-app` |
| Entry point | `src/server.js` |
| Startup command | `npm start` (equivalent to `node src/server.js`) |
| Port / host | `8080` / `0.0.0.0` |
| Environment | `NODE_ENV=production`, `LOG_LEVEL=info` |
| Log file | `/var/log/releaseguard/application.log` |
| CloudWatch log group | `/releaseguard/prod/application` (proposed) |
| Health / version | `GET /health`, `GET /version` |
| Graceful shutdown cap | 10 s in the app, `TimeoutStopSec=30` in the unit |
| Deployment tooling root | `/opt/releaseguard/deployment` |
| Release manifest | `/opt/releaseguard/release-manifest.json` |

**Pending Member 1 confirmation:** VPC/subnets, ALB target group + health check
settings, ASG launch template user data (Node.js, CodeDeploy agent, CloudWatch
agent), instance profile permissions, artifact bucket, and whether instances
have outbound internet access for `npm ci` (see §7).

---

## 2. Lifecycle hook sequence

CodeDeploy runs these in order. DownloadBundle, Install, BlockTraffic and
AllowTraffic are the agent's own work, not hooks:

```
1  ApplicationStop     <- runs the PREVIOUS successful revision's script; skipped on first deployment
2  DownloadBundle      <- agent extracts the revision into
                          /opt/codedeploy-agent/deployment-root/<deployment-group>/<deployment-id>/deployment-archive
3  BeforeInstall       <- runs from that bundle, BEFORE any file has been copied
4  Install             <- agent copies the `files:` mappings and applies `permissions:`
5  AfterInstall
6  ApplicationStart
7  ValidateService
8  BlockTraffic        <- agent deregisters the ORIGINAL instance; blue-green only
9  AllowTraffic        <- agent registers the REPLACEMENT instance: traffic rerouting starts here
10 AfterAllowTraffic
```

| # | Hook | `location:` (bundle-relative) | Timeout | runas | What it does |
| --- | --- | --- | --- | --- | --- |
| 1 | `ApplicationStop` | `deployment/scripts/stop.sh` | 60 s | root | Stops `releaseguard.service` if installed and active. Exits 0 when the unit or systemctl is absent (fresh instance). |
| 3 | `BeforeInstall` | `deployment/scripts/before_install.sh` | 180 s | root | Verifies Node.js 22 + npm + curl, creates the `releaseguard` user/group, creates `/opt/uc03-app`, `/opt/releaseguard`, `/var/log/releaseguard`, `/var/lib/releaseguard`, `/var/cache/releaseguard/npm` with correct ownership. Touches only host state, because the new revision is not on disk yet. The account is created **before** any directory is assigned to it: `ensure_dir` runs `install -d -o releaseguard -g releaseguard`, and `install(1)` rejects an owner or group that does not exist. |
| 5 | `AfterInstall` | `deployment/scripts/install.sh` | 600 s | root | Confirms the revision landed, hands the tree to `releaseguard` for `npm ci --omit=dev`, installs the unit from the bundle to `/etc/systemd/system/`, runs `systemctl daemon-reload`, then restores root ownership with group read access. |
| 6 | `ApplicationStart` | `deployment/scripts/start.sh` | 120 s | root | `systemctl enable` + `systemctl restart`, then waits for `active`. Dumps `systemctl status`/`journalctl` and fails if it never activates. |
| 7 | `ValidateService` | `deployment/scripts/validate.sh` | 180 s | root | Bounded `GET /health` (200 + `status=healthy`), `/version` must equal the deployed `package.json` version, `/` must return the dashboard. |
| 10 | `AfterAllowTraffic` | `deployment/scripts/after_allow_traffic.sh` | 60 s | root | Runs **after** the replacement instance is registered with the target group, i.e. after traffic rerouting has started. Reads the installed release version from `/opt/uc03-app/package.json` and fails for 3.0.0 only (the controlled post-traffic rollback demonstration). A missing or unreadable `package.json` gets its own diagnostic, never the deliberate one. Stops nothing, changes no registration, calls no AWS API. |

Why these shapes:

* **Hook locations are bundle-relative.** AWS resolves `hooks.location` against
  the root of the revision bundle, so `deployment/scripts/stop.sh` means
  `<deployment-archive>/deployment/scripts/stop.sh`. An absolute path is joined
  onto that directory by the agent and can never resolve, which is why
  `verify_artifact.sh` rejects absolute locations.
* **Hooks execute from the bundle, not from `/opt/releaseguard/deployment`.**
  Every script sources `common.sh` from its own directory (`${BASH_SOURCE[0]}`),
  so it works from whichever bundle is running and never depends on the agent's
  current working directory.
* **First deployment vs. replacement.** On a fresh instance `ApplicationStop` is
  skipped and `BeforeInstall` runs with nothing installed: it creates every path
  it needs instead of assuming one exists.
* **Rollback.** CodeDeploy re-runs the *previous* revision's AppSpec and hooks
  from *its* bundle. Because the scripts travel with the revision and only touch
  absolute host paths that both revisions agree on (`/opt/uc03-app`,
  `/var/log/releaseguard`), a rollback needs no special handling here.
* **Pre-traffic vs. post-traffic failure.** `ValidateService` runs before the
  replacement instance is registered with the target group, so a failure there
  is contained without any traffic shift and CodeDeploy reports that automatic
  rollback was not needed. `AfterAllowTraffic` runs after that registration, so a
  failure there is a post-traffic failure and is what forces an automatic
  rollback. Both hooks exist for exactly that reason; the V3 demonstration lives
  in the post-traffic one.
  ([lifecycle hooks](https://docs.aws.amazon.com/codedeploy/latest/userguide/reference-appspec-file-structure-hooks.html),
  [rollback and redeploy](https://docs.aws.amazon.com/codedeploy/latest/userguide/deployments-rollback-and-redeploy.html),
  [blue-green deployment groups](https://docs.aws.amazon.com/codedeploy/latest/userguide/deployment-groups-create-blue-green.html))
* **Repeat deployments and `file_exists_behavior`.** The setting is declared
  **once**, as a top-level key beside `files:` (`file_exists_behavior: OVERWRITE`),
  and applies to every mapping. It is deliberately *not* repeated inside each
  `- source:` entry: AWS documents the top-level form, and the validator rejects
  a per-mapping copy. The default (`DISALLOW`) fails the deployment when a file
  already exists at the destination but was not part of the previous successful
  revision - exactly the case after a rollback, a manual repair or a partially
  failed deploy.
* **Idempotency.** No hook deletes the application directory, the log directory
  or anything under `/opt/codedeploy-agent`. `install.sh` replaces `node_modules`
  only through `npm ci` inside `/opt/uc03-app`, and repeat runs converge. Logs are
  appended, never truncated.
* **No rollback logic in the scripts.** They never touch ALB listeners, target
  groups or Auto Scaling Groups. CodeDeploy owns that orchestration; the scripts
  only decide pass/fail.

---

## 3. buildspec phases

| Phase | Commands |
| --- | --- |
| `install` | `runtime-versions: nodejs: 22`; print `node`/`npm`/`bash` versions; **fail unless `node --version` starts with `v22.`**; install **pinned Trivy 0.77.0** with a SHA-256 check (`deployment/ci/install_trivy.sh`). |
| `pre_build` | `npm ci` in `application/` (subshell, so the build shell never leaves the source root); `npm test` (whole suite); `npm audit --audit-level=high`; Trivy `fs --scanners vuln --severity HIGH,CRITICAL --exit-code 1`; Trivy `fs --scanners secret --exit-code 1`. |
| `build` | `verify_artifact.sh` (AppSpec, hook paths, `bash -n`, LF checks, buildspec sanity); `package_artifact.sh` (clean staging + allowlisted copy + `release-manifest.json`); `verify_artifact.sh --staging` (inventory, prohibited files, secret scan, manifest consistency). |
| `post_build` | Export `APP_VERSION` and `RELEASE_COMMIT` **read back from `release-manifest.json`**, so the pipeline variables cannot drift from the artifact; print the manifest. |
| `artifacts` | `base-directory: deployment/build/staging`, `files: '**/*'`, `name: BuildArtifact`. CodeBuild zips it, so `appspec.yml` is at the archive root. |

Fail-fast rules: no `|| true`, no `set +e`, no skipped scan. A failing test, a
high/critical vulnerability, a Trivy finding or a structural problem stops the
build, and CodeDeploy never receives an artifact.

**Network used by the build.** `npm ci` reaches `registry.npmjs.org`; the pinned
Trivy binary is downloaded from GitHub releases by `deployment/ci/install_trivy.sh`
(checksum-verified), and Trivy fetches its vulnerability database from
`ghcr.io/aquasecurity/trivy-db` on first run. All three are public internet hosts:
AWS VPC endpoints only expose AWS services, so they cannot reach
`registry.npmjs.org`, `github.com` or `ghcr.io`.

The approved CodeBuild project (`terraform/modules/pipeline`) has **no
`vpc_config`**, so the build runs on CodeBuild's AWS-managed networking, which
already has public internet egress — no NAT gateway, subnet or VPC endpoint is
involved. If a VPC is ever attached instead, real egress must be provided
explicitly (NAT gateway or HTTP proxy). Attaching the project to a "public"
subnet is **not** sufficient on its own: CodeBuild does not assign a public IP
address to its VPC ENIs, so a route to an internet gateway still gives no access
to `registry.npmjs.org`. The database is cached in `/tmp/trivy-cache` for the
build only. With no egress the build fails at the npm or Trivy step rather than
skipping the scan.

**Required CodeBuild image (for the future pipeline module):**
`aws/codebuild/standard:7.0` (x86_64, Linux, **Ubuntu-based** — this is the build
container only, not the deployment target; the EC2 target stays Amazon Linux 2023),
`type: LINUX_CONTAINER`, `computeType: SMALL` is sufficient,
`privilegedMode: false` (no Docker build), `runtime-versions: nodejs: 22`.
The build runs as root, so `/usr/local/bin` is writable for the Trivy binary.
The service role needs `s3:PutObject` on the pipeline artifact bucket and
CloudWatch Logs permissions; the build makes **no AWS API calls**.

---

## 4. Artifact packaging

`deployment/scripts/package_artifact.sh` reproduces exactly what CodeBuild
publishes, using an allowlist (never `cp -R .`):

```
appspec.yml
application/package.json
application/package-lock.json
application/src/{app.js,server.js,logger.js,data/events.js}
application/public/{index.html,styles.css,app.js,assets/*.svg}
deployment/scripts/{common,stop,before_install,install,start,validate,after_allow_traffic}.sh
deployment/systemd/releaseguard.service
release-manifest.json
```

21 files, ~201 KiB before compression. Deliberately **excluded**: `node_modules`,
`.git`, `.env*`, tests (including `tests/helpers/fault-injector.js`),
`buildspec.yml`, Terraform, logs, zips, keys, and the CI-only tooling
(`package_artifact.sh`, `verify_artifact.sh`, `deployment/ci/`). Nothing under
`deployment/` runs on the instance except `common.sh`, the six hooks and the
systemd unit, so nothing else is shipped.

**Executable bits.** The CodeDeploy agent executes a hook from the extracted
bundle, so the mode bits must be inside the archive. The appspec `permissions`
block cannot help here: it applies to the *installed* copy and only from the
Install event onwards. `package_artifact.sh` therefore `chmod 0755`s the six
runtime scripts before zipping and fails if any of them is not executable;
`verify_artifact.sh` re-checks the mode in the staged tree **and** in the zip
(`external_attr >> 16 & 0o111`). The local zip is written with
`zipfile.ZipInfo.from_file`, which preserves Unix modes.

`release-manifest.json` (written by the packaging script) carries the
application name, `package.json` version, `releaseId`, commit/branch/subject,
`commitSource` (`codebuild` | `git-worktree` | `unavailable`), `worktreeDirty`,
build id and producer, and the runtime contract. In CodeBuild the commit comes
from `CODEBUILD_RESOLVED_SOURCE_VERSION` and no `.git` directory is required.

The local zip (`deployment/build/BuildArtifact.zip`) is for inspection only and
is git-ignored. The production artifact is the **staging directory**; CodeBuild
zips it once, so there is no nested zip.

---

## 5. EC2 prerequisites (Member 1)

1. Amazon Linux 2023, x86_64, with systemd.
2. **Node.js 22.x system-wide** at `/usr/bin/node` or `/usr/local/bin/node`
   (`dnf install nodejs22` or a NodeSource RPM). The unit runs
   `/usr/bin/env node`, i.e. systemd's default PATH; an `nvm`-only install is
   invisible to systemd and `before_install.sh` fails loudly in that case.
3. `npm` on the default PATH (`before_install.sh` verifies it).
4. `curl` (present on AL2023; used by `ValidateService`).
5. CodeDeploy agent running and able to reach the CodeDeploy endpoint.
6. Instance profile allowing CodeDeploy/S3 artifact access and CloudWatch Logs.
7. **Outbound HTTPS to `registry.npmjs.org`** for `npm ci --omit=dev`
   (NAT gateway or HTTP proxy — an AWS interface endpoint only exposes AWS
   services and cannot serve the public npm registry).
8. Security group: inbound `8080` from the ALB security group only.
9. ALB target group health check: `GET /health`, matcher `200`, and
   `deregistration_delay` short enough for a fast blue/green cutover.

---

## 6. Application user and permissions

`before_install.sh` creates the account if missing (`useradd --system --gid
releaseguard --no-create-home --shell /sbin/nologin`) and refuses to continue if
`releaseguard` resolves to uid 0.

| Path | Owner | Mode | Why |
| --- | --- | --- | --- |
| `/opt/uc03-app` | `root:releaseguard` | `0750` | read-only application tree; the service can read but not rewrite its own code |
| `/opt/uc03-app/**` | `root:releaseguard` | dirs `0750`, files `0640` | `u=rwX,g=rX,o=` |
| `/opt/uc03-app/node_modules` | `root:releaseguard` | `0750`/`0640` | installed by `npm ci` as `releaseguard`, then handed back to root |
| `/opt/releaseguard/deployment` | `root:root` | `0755` | deployment tooling, not app-writable |
| `/etc/systemd/system/releaseguard.service` | `root:root` | `0644` | unit file |
| `/var/log/releaseguard` | `releaseguard:releaseguard` | `0750` | app log directory |
| `/var/log/releaseguard/application.log` | `releaseguard:releaseguard` | `0640` | stdout/stderr |
| `/var/lib/releaseguard`, `/var/cache/releaseguard/npm` | `releaseguard:releaseguard` | `0750` | npm `HOME` + cache |

`install.sh` is the single source of truth for that policy. It temporarily hands
`/opt/uc03-app` to `releaseguard` (npm `ci` must be able to delete and recreate
`node_modules`), then restores `root:releaseguard` with `u=rwX,g=rX,o=` once the
install is finished. The appspec `permissions` block applies the same policy
during the Install event, so a failed hook still leaves a coherent tree.

The application never runs as root: the unit sets `User=`/`Group=releaseguard`,
`NoNewPrivileges=true`, `ProtectSystem=strict`, `ProtectHome=true`,
`PrivateTmp=true` and a `0027` umask. Hooks run as root only because they call
`systemctl`, `chown` and `useradd`.

`ProtectSystem=strict` makes the whole filesystem read-only for the service
except `/dev`, `/proc`, `/sys` and the paths systemd itself grants. The service
only reads `/opt/uc03-app` and writes `/var/log/releaseguard` (via
`LogsDirectory=releaseguard`), so nothing the runtime needs is blocked. No
`ReadWritePaths` is required, and adding one would weaken the unit.

---

## 7. Runtime installation and network requirements

`npm ci --omit=dev` runs **on the instance** during `AfterInstall`, as the
unprivileged user, with `HOME=/var/lib/releaseguard` and
`npm_config_cache=/var/cache/releaseguard/npm`.

Consequences to plan for:

* The instance needs real outbound HTTPS internet egress to `registry.npmjs.org`.
  AWS VPC endpoints only expose AWS services and cannot reach the public npm
  registry, so a private subnet needs a NAT gateway (or a proxy); without one the
  deployment fails at `AfterInstall`.
* Deployment time includes the registry round-trip (typically 20–40 s).
* An offline strategy (vendored tarballs, a warm npm cache baked into the AMI, or
  shipping `node_modules` in the artifact) is **not implemented**. It is a
  deliberate follow-up, not an oversight.

---

## 8. systemd service management

```bash
sudo systemctl status releaseguard.service
sudo systemctl restart releaseguard.service
sudo journalctl -u releaseguard.service -n 50 --no-pager
sudo tail -f /var/log/releaseguard/application.log
```

`ExecStart=/usr/bin/env node /opt/uc03-app/src/server.js` — the contract says
`npm start`, and `package.json` maps that to the same command. Calling `node`
directly keeps systemd's main PID on the application: with `npm start` the main
PID would be the npm wrapper, SIGTERM would have to be forwarded, and the 10 s
graceful drain in `src/server.js` would be unreliable.

`Restart=on-failure` with `RestartSec=5s` restarts a crashed process;
`KillSignal=SIGTERM` + `TimeoutStopSec=30` leave room for the app's 10 s drain
before SIGKILL. `LogsDirectory=releaseguard` creates the log directory with the
right ownership even under `ProtectSystem=strict`.

### Logging and rotation

`StandardOutput=append:` / `StandardError=append:` (systemd ≥ 240, AL2023 ships
252) write both streams to `/var/log/releaseguard/application.log`, appending
across restarts. One JSON record per line, so CloudWatch Logs can filter on
`event`, `level` and `status` without an agent-side pattern.

**Rotation is not handled by this bundle.** The CloudWatch agent ships the file,
but nothing truncates it, so a long-lived instance grows it without bound. Add a
logrotate drop-in (`rotate 14`, `daily`, `compress`, `copytruncate` — `copytruncate`
because systemd holds the file descriptor open) or point the CloudWatch agent at
a `log_group_name` and rely on agent-side streaming plus a rotation policy.
This is recorded as an open item rather than silently ignored.

---

## 9. Health, version and rollback behaviour

`validate.sh` is the deployment gate:

1. `systemctl is-active --quiet releaseguard.service`.
2. `GET http://127.0.0.1:8080/health` — up to **15 attempts**, each bounded by
   `curl --max-time 5` plus a 2 s sleep, so the worst case is
   **15 × (5 + 2) = 105 s**, still inside the 180 s hook timeout. A healthy app
   passes on the first attempt, because the sleep only runs after a failure.
   Requires HTTP 200 **and** `"status":"healthy"`.
3. `GET /version` — the reported `version` must equal the `version` in the
   deployed `/opt/uc03-app/package.json` (catches a stale or mismatched revision).
4. `GET /` — must return 200 and contain `CampusEvents`.

On failure it prints the last status code, the last health body, `systemctl
status`, the last 40 journal lines and the last 20 log lines (no secrets, no
tokens, no personal data), then exits non-zero.

**Failure → rollback.** A non-zero hook exit marks the deployment failed. With
auto-rollback enabled on the deployment group, CodeDeploy redeploys the last
known-good revision and re-points the ALB target group. The scripts themselves
never move traffic.

---

## 10. Reproducing the local validation

From the repository root, with Node.js 22 and `bash`:

```bash
# 1. Application
cd application && npm ci && npm test && npm audit --audit-level=high && cd ..

# 2. Deployment inputs: AppSpec, hook paths, bash -n, LF, buildspec sanity
bash deployment/scripts/verify_artifact.sh

# 3. Stage the artifact (and optionally a local zip for inspection)
bash deployment/scripts/package_artifact.sh --zip

# 4. Inspect the archive
python3 -m zipfile -l deployment/build/BuildArtifact.zip

# 5. systemd unit syntax (no service is installed or started)
systemd-analyze verify deployment/systemd/releaseguard.service

# 6. Pinned Trivy install + the exact scans buildspec.yml runs
bash deployment/ci/install_trivy.sh /tmp/trivy-bin
/tmp/trivy-bin/trivy fs --scanners vuln --severity HIGH,CRITICAL --exit-code 1 \
  --no-progress --skip-dirs application/node_modules .
/tmp/trivy-bin/trivy fs --scanners secret --exit-code 1 --no-progress \
  --skip-dirs .git --skip-dirs application/node_modules .
```

Hook scripts need root, systemd and `/opt`, so they are **not** run on a
developer machine. Two things are available instead:

```bash
# 7. Mocked lifecycle harness: isolated copy of the hooks, absolute paths
#    rewritten under deployment/build/hook-harness, stub systemctl/useradd/
#    runuser/chown/install/npm/curl on PATH. Proves ordering, fresh-instance and
#    idempotency logic. It is NOT evidence that a real EC2 deployment works.
bash deployment/ci/hook_harness.sh

# 8. Negative control for the fresh-instance ordering regression. The harness
#    re-creates the pre-fix defect (ensure_dir before ensure_group) in its own
#    copy of before_install.sh; the run MUST fail, which is what proves the
#    regression check and the strict `install` stub actually have teeth.
bash deployment/ci/hook_harness.sh --legacy-ordering   # expected: exit 1

# 9. AppSpec schema regression tests (temp fixtures only, see below)
bash deployment/ci/test_appspec_validation.sh
```

The mocked `install` rejects `-o`/`-g` for an account that does not exist, exactly
as `install(1)` does, so a hook that assigns ownership before creating
`releaseguard` fails in the harness instead of on a fresh EC2 instance.

### AppSpec schema validation (CI dependency)

`deployment/scripts/verify_artifact.sh` validates `appspec.yml` **structurally** at
three points: the repository source, the staged artifact, and the generated zip
(the archive's `appspec.yml` is extracted to a temp dir and re-validated, so a
stale or hand-edited copy inside a zip fails even when the working tree is valid).

The schema check is `deployment/ci/validate_appspec.py`, which parses the document
with **PyYAML, pinned to 6.0.1**. A generic parser is not enough on its own: `type: file`
is perfectly valid YAML and only invalid against the CodeDeploy schema — which is
exactly how deployment `d-207QKN66M` reached `BeforeInstall` on both instances and
then failed with `permissions[0].type: invalid type: string 'file', expected a
sequence`. The validator therefore checks field names, value types, allowed
enumerations (`type` elements are `file`/`directory`), required keys, relative hook
locations and integer hook timeouts.

* **Why a dependency:** no YAML parser ships with bash/awk, and grepping for the
  word `type` cannot distinguish a scalar from a sequence.
* **How it is installed:** `buildspec.yml` runs
  `python3 -m pip install --quiet --disable-pip-version-check "pyyaml==6.0.1"` in
  the `install` phase. Locally, Ubuntu's `python3-yaml` package provides 6.0.1.
* **Where it is not:** PyYAML is CI-only. The validator lives under `deployment/ci/`,
  which `package_artifact.sh` never stages, so neither the script nor the
  dependency reaches an EC2 instance. If PyYAML is missing the validator
  **fails closed** — it never silently skips the check.

Regression tests for the gate itself (every fixture is a temp file; the real
AppSpec, the staging tree and the packaged zip are never modified):

```bash
bash deployment/ci/test_appspec_validation.sh
```

Twelve checks, all negative cases asserting a nonzero exit *and* a diagnostic that
names the offending entry: the corrected AppSpec is accepted; the AppSpec from
commit `60b0ed5` is rejected; a scalar `type:` in each of the three permission
entries is rejected; an unsupported element, an empty sequence, an entry without
`object` and a non-sequence `permissions` section are rejected; and a zip whose
`appspec.yml` carries the defect fails archive validation while a zip built from
the valid staging tree passes.

Individual safe paths can also be exercised by hand:

```bash
# Fresh-instance path: no systemd present -> exit 0
PATH="$PWD/deployment/build/mockbin" bash deployment/scripts/stop.sh

# Privilege guards: exit 1 with a clear message
bash deployment/scripts/before_install.sh   # "must run as root"
bash deployment/scripts/install.sh          # "must run as root"
bash deployment/scripts/start.sh            # "must run as root"
```

---

## What is not verified

**Outcome.** Most rows below have since been exercised on AWS: the hooks ran on AL2023 under systemd,
CodeBuild executed `buildspec.yml`, CodeDeploy ran the full blue-green lifecycle including an automatic
rollback, and the artifact's executable hook bits survived into the real deployment. The table is kept
as written because it records which claims were unproven *before* the first deployment — that honesty is
part of the evidence. Four rows remain genuinely unverified after the AWS runs: CloudWatch log
delivery of `/var/log/releaseguard/application.log`, `TimeoutStopSec` behaviour under load, a Trivy scan
of the *installed* `node_modules`, and the local archive mode bits (a DrvFs quirk on this workstation).

| Item | Why | How to verify |
| --- | --- | --- |
| Any hook against real systemd/AL2023 | no AL2023, no systemd in the dev environment | first green deployment, then `journalctl`/CodeDeploy log |
| The mocked harness (`deployment/ci/hook_harness.sh`) proving EC2 behaviour | every privileged command and every host path is stubbed | it proves script logic only; the first real deployment is the evidence |
| CodeBuild execution of `buildspec.yml` | no AWS account access from here | run the build project; the pipeline module (M2.9/M2.10) will do it |
| CodeDeploy lifecycle, rollback, ALB cutover | no deployment group exists yet | blue/green deployment with a deliberately failing revision |
| CloudWatch agent shipping the log file | agent not installed here | check the `/releaseguard/prod/application` stream |
| `npm ci` as `releaseguard` on EC2 | requires the account + directories | `sudo -u releaseguard npm ci --omit=dev` on a test instance |
| `TimeoutStopSec` behaviour under load | needs systemd | `systemctl stop` during a request burst |
| Trivy scan of *installed* `node_modules` | scans the lockfile, not the installed tree | `trivy rootfs`/`image` scan once an AMI exists |
| CodeDeploy accepting the AppSpec | the schema gate proves the document matches the documented EC2/Linux structure, not that agent 2.1.4 accepts every value | a real deployment that reaches `BeforeInstall` and beyond (the exact failure this gate now prevents is `d-207QKN66M`) |
| Archive mode bits on this workstation | the repo lives on a DrvFs mount where every file reports `0777` and `chmod` is a no-op, so the local zip shows `0777` for all 20 entries | build the artifact on Linux (CodeBuild does); `package_artifact.sh` sets `0755`/`0644` explicitly and `verify_artifact.sh` asserts the hook bits |

---

## 11. Remaining dependencies on Member 1

> **Status: all seven items were satisfied before the first deployment.** Node.js 22, the CodeDeploy and
> CloudWatch agents, npm registry egress, the CodeBuild project, the CodeDeploy application/deployment
> group, the artifact bucket with its IAM roles and the log-retention policy are all in place, and the
> releases below were deployed through them. The list is kept as the historical hand-off record; the one
> item still open in practice is log rotation inside the instance (see § 8).

1. Confirm or correct the deployment contract in §1 (paths, user, port, log group).
2. Provide Node.js 22.x system-wide and the CodeDeploy + CloudWatch agents.
3. Provide outbound npm registry access (or approve an offline packaging strategy).
4. Create the CodeBuild project (`standard:7.0`, Node.js 22, no privileged mode).
5. Create the CodeDeploy application/deployment group and the ALB target groups
   with `GET /health` health checks and auto-rollback enabled.
6. Provide the artifact bucket and the IAM roles (build, deploy, instance).
7. Confirm log rotation policy for `/var/log/releaseguard/application.log`.

---

## 12. Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| `BeforeInstall` fails with "no Node.js binary at /usr/bin/node" | Node installed via nvm, or not installed system-wide |
| `AfterInstall` fails at `npm ci` | no outbound access to `registry.npmjs.org`, or the cache dir is not writable by `releaseguard` |
| `ApplicationStart` fails, `status=203/EXEC` | `node` not on systemd's PATH |
| `ApplicationStart` fails, `status=1/FAILURE` | port 8080 already in use, or the app exited at startup — read the log |
| `ValidateService` fails on `/version` mismatch | the artifact and the installed `package.json` disagree (stale copy) |
| `ValidateService` fails on `/health` | app started but is not serving; check `journalctl -u releaseguard` |
| Hook fails with `\r: command not found` | CRLF line endings survived into the artifact; `verify_artifact.sh` should have caught it |
