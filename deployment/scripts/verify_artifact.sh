#!/usr/bin/env bash
#
# Validates the deployment inputs and (optionally) a packaged artifact.
#
# Used twice:
#   1. In CI, before packaging, to prove appspec.yml and the hook scripts agree.
#   2. In CI and locally, against the staged artifact, to prove the archive
#      CodeDeploy will receive contains exactly what appspec.yml expects.
#
# Usage:
#   verify_artifact.sh                          # source inputs only
#   verify_artifact.sh --staging <dir>          # + staged artifact inventory
#   verify_artifact.sh --staging <dir> --zip <file>
#
# Exit codes: 0 = every check passed, 1 = at least one check failed, 2 = usage.
#
# It reports every problem it finds instead of stopping at the first one, so a
# single CI run shows the complete list.
#
# ShellCheck: SC2015 is disabled because ok() and bad() always return 0, so
# `test && ok ... || bad ...` is a safe if/else here. SC2016 is disabled because
# the embedded node scripts are single-quoted on purpose.
# shellcheck disable=SC2015
# shellcheck disable=SC2016

set -Eeuo pipefail

HOOK_NAME="verify_artifact"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
# shellcheck source=./common.sh
source "${SCRIPT_DIR}/common.sh"

STAGING_DIR=""
ZIP_FILE=""
REQUIRED_HOOKS="ApplicationStop BeforeInstall AfterInstall ApplicationStart ValidateService AfterAllowTraffic"

usage() {
  cat <<'EOF'
Usage: verify_artifact.sh [--staging <dir>] [--zip <file>]

  --staging <dir>  Also verify a staged artifact directory.
  --zip <file>     Also inspect a packaged zip (requires python3).
  -h, --help       Show this help.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --staging)
      [ "$#" -ge 2 ] || { usage >&2; exit 2; }
      STAGING_DIR="$2"
      shift 2
      ;;
    --zip)
      [ "$#" -ge 2 ] || { usage >&2; exit 2; }
      ZIP_FILE="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      printf 'unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# Scratch space for files extracted out of the zip. Removed on exit.
TMP_DIR=""
cleanup_tmp() {
  if [ -n "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup_tmp EXIT

problems=0

ok() { printf '  ok    %s\n' "$*"; }
bad() {
  printf '  FAIL  %s\n' "$*" >&2
  problems=$((problems + 1))
}
section() { printf '\n[%s] %s\n' "$HOOK_NAME" "$*"; }

# A CR anywhere in a YAML or shell file breaks bash and confuses parsers.
has_cr() { LC_ALL=C grep -q $'\r' "$1" 2>/dev/null; }
has_bom() {
  [ "$(LC_ALL=C head -c 3 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = "efbbbf" ]
}

APPSPEC="${REPO_ROOT}/appspec.yml"
BUILDSPEC="${REPO_ROOT}/buildspec.yml"
UNIT_SOURCE="${REPO_ROOT}/deployment/systemd/${SERVICE_NAME}"

# ---------------------------------------------------------------------------
section "deployment inputs"
# ---------------------------------------------------------------------------

if [ -f "$APPSPEC" ]; then
  ok "appspec.yml exists at the repository root"
  has_cr "$APPSPEC" && bad "appspec.yml contains CRLF line endings" || ok "appspec.yml is LF-only"
  has_bom "$APPSPEC" && bad "appspec.yml starts with a UTF-8 BOM" || ok "appspec.yml has no BOM"
  LC_ALL=C grep -q $'\t' "$APPSPEC" && bad "appspec.yml contains tab characters (YAML requires spaces)" || ok "appspec.yml has no tabs"
else
  bad "appspec.yml is missing from the repository root"
fi

if [ -f "$BUILDSPEC" ]; then
  ok "buildspec.yml exists at the repository root"
  has_cr "$BUILDSPEC" && bad "buildspec.yml contains CRLF line endings" || ok "buildspec.yml is LF-only"
  grep -Eq '^version:[[:space:]]*0\.2[[:space:]]*$' "$BUILDSPEC" \
    && ok "buildspec.yml declares version 0.2" \
    || bad "buildspec.yml must declare 'version: 0.2'"
  grep -Eq '^[[:space:]]*base-directory:[[:space:]]*deployment/build/staging[[:space:]]*$' "$BUILDSPEC" \
    && ok "buildspec.yml publishes deployment/build/staging as the artifact" \
    || bad "buildspec.yml artifacts.base-directory must be deployment/build/staging"
  grep -Eq '^[[:space:]]*name:[[:space:]]*BuildArtifact[[:space:]]*$' "$BUILDSPEC" \
    && ok "buildspec.yml names the artifact BuildArtifact" \
    || bad "buildspec.yml must name the artifact BuildArtifact"

  # A list item written as "- key: value" is a YAML MAPPING, not a string, and
  # CodeBuild rejects the buildspec. An unquoted ": " inside a command is
  # therefore always a bug, and a silent one until the build runs.
  if grep -nE '^[[:space:]]*-[[:space:]]+[^"#]*:[[:space:]]' "$BUILDSPEC" >/dev/null 2>&1; then
    bad "buildspec.yml has command entries that YAML parses as mappings (unquoted ': ')"
    grep -nE '^[[:space:]]*-[[:space:]]+[^"#]*:[[:space:]]' "$BUILDSPEC" >&2 || true
  else
    ok "buildspec.yml commands are plain YAML strings"
  fi
else
  bad "buildspec.yml is missing from the repository root"
fi

if [ -f "$UNIT_SOURCE" ]; then
  ok "systemd unit source exists"
  has_cr "$UNIT_SOURCE" && bad "systemd unit contains CRLF line endings" || ok "systemd unit is LF-only"
  grep -Eq '^User=releaseguard$' "$UNIT_SOURCE" && ok "unit runs as User=releaseguard" || bad "unit must set User=releaseguard"
  grep -Eq '^Group=releaseguard$' "$UNIT_SOURCE" && ok "unit runs as Group=releaseguard" || bad "unit must set Group=releaseguard"
  grep -Eq "^WorkingDirectory=${APP_DIR}$" "$UNIT_SOURCE" && ok "unit WorkingDirectory=${APP_DIR}" || bad "unit must set WorkingDirectory=${APP_DIR}"
  grep -Eq '^Restart=on-failure$' "$UNIT_SOURCE" && ok "unit sets Restart=on-failure" || bad "unit must set Restart=on-failure"
  grep -Eq '^KillSignal=SIGTERM$' "$UNIT_SOURCE" && ok "unit stops with SIGTERM" || bad "unit must set KillSignal=SIGTERM"
  grep -Eq "^StandardOutput=append:${LOG_FILE}$" "$UNIT_SOURCE" && ok "stdout is appended to ${LOG_FILE}" || bad "unit must append stdout to ${LOG_FILE}"
  grep -Eq "^StandardError=append:${LOG_FILE}$" "$UNIT_SOURCE" && ok "stderr is appended to ${LOG_FILE}" || bad "unit must append stderr to ${LOG_FILE}"

  # TimeoutStopSec must exceed the application's 10s graceful drain cap.
  stop_timeout="$(sed -n 's/^TimeoutStopSec=\([0-9]\+\)s\?$/\1/p' "$UNIT_SOURCE" | head -n1)"
  if [ -n "$stop_timeout" ] && [ "$stop_timeout" -gt 10 ]; then
    ok "TimeoutStopSec=${stop_timeout}s exceeds the 10s application drain cap"
  else
    bad "TimeoutStopSec must be greater than the 10s graceful shutdown cap"
  fi

  grep -Eq '^(User|Group)=root$' "$UNIT_SOURCE" && bad "unit must not run as root" || ok "unit never runs the application as root"
else
  bad "deployment/systemd/${SERVICE_NAME} is missing"
fi

# ---------------------------------------------------------------------------
section "appspec.yml schema (structural)"
# ---------------------------------------------------------------------------

# Parsed, not grepped. `type: file` is valid YAML and only invalid against the
# CodeDeploy schema - which is exactly how deployment d-207QKN66M failed on both
# instances:
#   permissions[0].type: invalid type: string 'file', expected a sequence
# The validator lives in deployment/ci/ because it is CI-only tooling: neither it
# nor its PyYAML dependency is ever staged into the deployment artifact.
APPSPEC_VALIDATOR="${SCRIPT_DIR}/../ci/validate_appspec.py"
APPSPEC_SCHEMA_READY=0

if ! command -v python3 >/dev/null 2>&1; then
  bad "python3 is required to validate the AppSpec schema structurally"
elif [ ! -f "$APPSPEC_VALIDATOR" ]; then
  bad "deployment/ci/validate_appspec.py is missing; the AppSpec schema cannot be checked"
elif ! python3 -c 'import yaml' >/dev/null 2>&1; then
  bad "PyYAML is missing; install the pinned CI dependency with 'python3 -m pip install pyyaml==6.0.1'"
else
  APPSPEC_SCHEMA_READY=1
  ok "AppSpec schema validator ready (python3 + PyYAML $(python3 -c 'import yaml; print(yaml.__version__)'))"
fi

# validate_appspec <label> <path>
validate_appspec() {
  local label="$1" file="$2" output status=0

  if [ "$APPSPEC_SCHEMA_READY" -ne 1 ]; then
    bad "AppSpec schema not validated for ${label} (validator unavailable)"
    return 0
  fi

  if [ ! -f "$file" ]; then
    bad "AppSpec schema not validated for ${label}: ${file} does not exist"
    return 0
  fi

  output="$(python3 "$APPSPEC_VALIDATOR" "$file" 2>&1)" || status=$?
  if [ "$status" -eq 0 ]; then
    ok "AppSpec schema valid (${label})"
  else
    bad "AppSpec schema invalid (${label})"
    printf '%s\n' "$output" >&2
  fi
}

validate_appspec "repository source" "$APPSPEC"

# ---------------------------------------------------------------------------
section "appspec.yml file mappings"
# ---------------------------------------------------------------------------

FILE_MAP=""
if [ -f "$APPSPEC" ]; then
  FILE_MAP="$(awk '
    /^files:[[:space:]]*$/ { infiles = 1; src = ""; next }
    infiles && /^[^[:space:]#]/ { infiles = 0 }
    infiles && /^[[:space:]]*-[[:space:]]*source:/ {
      src = $0
      sub(/^[[:space:]]*-[[:space:]]*source:[[:space:]]*/, "", src)
      gsub(/[[:space:]]+$/, "", src)
      next
    }
    infiles && /^[[:space:]]*destination:/ {
      dst = $0
      sub(/^[[:space:]]*destination:[[:space:]]*/, "", dst)
      gsub(/[[:space:]]+$/, "", dst)
      if (src != "") { print src "|" dst; src = "" }
      next
    }
  ' "$APPSPEC")"

  printf '%s\n' "$FILE_MAP" | grep -qx 'application/|/opt/uc03-app' \
    && ok "application/ maps to ${APP_DIR} (contents, not a nested directory)" \
    || bad "appspec.yml must map 'application/' to '${APP_DIR}'"

  printf '%s\n' "$FILE_MAP" | grep -qx "deployment/|${DEPLOY_DIR}" \
    && ok "deployment/ maps to ${DEPLOY_DIR}" \
    || bad "appspec.yml must map 'deployment/' to '${DEPLOY_DIR}'"

  printf '%s\n' "$FILE_MAP" | grep -qx "release-manifest.json|${DEPLOY_ROOT}" \
    && ok "release-manifest.json maps to ${DEPLOY_ROOT}" \
    || bad "appspec.yml must map 'release-manifest.json' to '${DEPLOY_ROOT}'"

  # Repeat deployments, rollbacks and manually repaired instances all leave
  # files at the destination that were not part of the previous revision.
  # CodeDeploy's default (DISALLOW) fails the deployment in that case, so the
  # files section must opt into OVERWRITE - ONCE, as a top-level key that
  # applies to every mapping. Repeating it inside individual mappings is not
  # the documented form and is rejected here.
  mapping_count="$(printf '%s\n' "$FILE_MAP" | grep -c '|' || true)"
  top_level_overwrite="$(grep -Ec '^file_exists_behavior:[[:space:]]*OVERWRITE[[:space:]]*$' "$APPSPEC" || true)"
  any_file_exists_key="$(grep -Ec '^[[:space:]]*file_exists_behavior:' "$APPSPEC" || true)"
  nested_file_exists_key="$(grep -Ec '^[[:space:]]+file_exists_behavior:' "$APPSPEC" || true)"

  if [ "$nested_file_exists_key" -ne 0 ]; then
    bad "file_exists_behavior must not be repeated inside file mappings (found ${nested_file_exists_key} indented occurrence(s))"
  elif [ "$top_level_overwrite" -eq 1 ] && [ "$any_file_exists_key" -eq 1 ]; then
    ok "file_exists_behavior: OVERWRITE is declared once at the top level (applies to all ${mapping_count} mappings)"
  elif [ "$any_file_exists_key" -eq 0 ]; then
    bad "the files section needs one top-level 'file_exists_behavior: OVERWRITE' declaration"
  else
    bad "file_exists_behavior must be declared exactly once, at the top level, as OVERWRITE"
  fi

  grep -Eq '^version:[[:space:]]*0\.0[[:space:]]*$' "$APPSPEC" && ok "appspec version is 0.0" || bad "appspec.yml must declare 'version: 0.0'"
  grep -Eq '^os:[[:space:]]*linux[[:space:]]*$' "$APPSPEC" && ok "appspec targets os: linux" || bad "appspec.yml must declare 'os: linux'"
  grep -Eq '^[[:space:]]*platform:[[:space:]]*' "$APPSPEC" && bad "appspec.yml must not contain ECS platform settings" || ok "no ECS-specific settings"
fi

# ---------------------------------------------------------------------------
section "appspec.yml lifecycle hooks"
# ---------------------------------------------------------------------------

HOOK_FIELDS=""
HOOK_PATHS=""
if [ -f "$APPSPEC" ]; then
  HOOK_FIELDS="$(awk '
    /^hooks:[[:space:]]*$/ { inhooks = 1; next }
    inhooks && /^[^[:space:]#]/ { inhooks = 0 }
    # Use two explicit character classes for compatibility with older AWK
    # implementations that lack POSIX interval-expression support.
    # The historical {2} expression reproduced the five false missing-hook
    # errors observed in CodeBuild build b43fc22e under original-awk 20121220.
    # The exact AWK implementation used by the failed AWS build is unconfirmed.
    inhooks && /^[[:space:]][[:space:]][A-Za-z]+:[[:space:]]*$/ {
      hook = $0
      sub(/^[[:space:]]+/, "", hook)
      sub(/:.*$/, "", hook)
      next
    }
    inhooks && /^[[:space:]]*-[[:space:]]*location:/ {
      v = $0
      sub(/^[[:space:]]*-[[:space:]]*location:[[:space:]]*/, "", v)
      gsub(/[[:space:]]+$/, "", v)
      print hook "|location|" v
      next
    }
    inhooks && /^[[:space:]]*timeout:/ {
      v = $0
      sub(/^[[:space:]]*timeout:[[:space:]]*/, "", v)
      gsub(/[[:space:]]+$/, "", v)
      print hook "|timeout|" v
      next
    }
    inhooks && /^[[:space:]]*runas:/ {
      v = $0
      sub(/^[[:space:]]*runas:[[:space:]]*/, "", v)
      gsub(/[[:space:]]+$/, "", v)
      print hook "|runas|" v
      next
    }
  ' "$APPSPEC")"

  hook_field() {
    printf '%s\n' "$HOOK_FIELDS" | awk -F'|' -v h="$1" -v f="$2" '$1 == h && $2 == f { print $3; exit }'
  }

  # The lifecycle hook of each name is expected at exactly this bundle-relative
  # path. Keeping it here (instead of accepting any path) means a rename cannot
  # silently leave appspec.yml pointing at a script the artifact does not ship.
  expected_hook_script() {
    case "$1" in
      ApplicationStop) printf 'deployment/scripts/stop.sh' ;;
      BeforeInstall) printf 'deployment/scripts/before_install.sh' ;;
      AfterInstall) printf 'deployment/scripts/install.sh' ;;
      ApplicationStart) printf 'deployment/scripts/start.sh' ;;
      ValidateService) printf 'deployment/scripts/validate.sh' ;;
      AfterAllowTraffic) printf 'deployment/scripts/after_allow_traffic.sh' ;;
    esac
  }

  for hook in $REQUIRED_HOOKS; do
    location="$(hook_field "$hook" location)"
    timeout_value="$(hook_field "$hook" timeout)"
    runas_value="$(hook_field "$hook" runas)"

    if [ -z "$location" ]; then
      bad "hook ${hook} is missing from appspec.yml"
      continue
    fi

    # AWS resolves hooks.location relative to the root of the revision bundle.
    # An absolute path is joined onto the bundle directory by the agent and can
    # never resolve, so it is rejected here instead of failing on the instance.
    case "$location" in
      /*)
        bad "hook ${hook} location must be relative to the revision bundle root (got absolute '${location}')"
        continue
        ;;
      *..*)
        bad "hook ${hook} location must not traverse outside the bundle (got '${location}')"
        continue
        ;;
    esac

    expected_script="$(expected_hook_script "$hook")"
    if [ "$location" = "$expected_script" ]; then
      ok "hook ${hook} location is bundle-relative: ${location}"
    else
      bad "hook ${hook} should point at ${expected_script} (got '${location}')"
    fi

    case "$timeout_value" in
      '' | *[!0-9]*) bad "hook ${hook} needs a finite integer timeout (got '${timeout_value}')" ;;
      *) ok "hook ${hook}: timeout ${timeout_value}s, runas ${runas_value:-unset}" ;;
    esac

    [ "$runas_value" = "root" ] || bad "hook ${hook} must run as root for systemctl access (got '${runas_value:-unset}')"

    # The hook must exist INSIDE the bundle that CodeDeploy extracts, because
    # that is the only copy that exists when the hook runs.
    if [ -n "$STAGING_DIR" ]; then
      hook_path="${STAGING_DIR}/${location}"
    else
      hook_path="${REPO_ROOT}/${location}"
    fi

    if [ -f "$hook_path" ]; then
      ok "hook script present in the bundle: ${location}"
      [ -x "$hook_path" ] || bad "hook script is not executable: ${location}"
    else
      bad "hook script missing from the bundle: ${location}"
    fi
  done

  # hook|bundle-relative-path, reused by the zip inspection below so the archive
  # is checked against appspec.yml instead of a guessed file name.
  for hook in $REQUIRED_HOOKS; do
    hook_location="$(hook_field "$hook" location)"
    [ -n "$hook_location" ] || continue
    case "$hook_location" in /* | *..*) continue ;; esac
    HOOK_PATHS="${HOOK_PATHS}${hook}|${hook_location}"$'\n'
  done
fi

# ---------------------------------------------------------------------------
section "shell scripts (syntax and line endings)"
# ---------------------------------------------------------------------------

while IFS= read -r script; do
  relative="${script#"${REPO_ROOT}/"}"

  if bash -n "$script" 2>/dev/null; then
    ok "bash -n ${relative}"
  else
    bad "bash -n failed for ${relative}"
    bash -n "$script" >&2 || true
  fi

  has_cr "$script" && bad "CRLF line endings in ${relative}" || ok "LF line endings in ${relative}"
done < <(find "${REPO_ROOT}/deployment" -type f -name '*.sh' | sort)

# ---------------------------------------------------------------------------
if [ -n "$STAGING_DIR" ]; then
  section "staged artifact: ${STAGING_DIR#"${REPO_ROOT}/"}"

  if [ ! -d "$STAGING_DIR" ]; then
    bad "staging directory does not exist"
  else
    REQUIRED_PATHS="
appspec.yml
release-manifest.json
application/package.json
application/package-lock.json
application/src/server.js
application/public/index.html
application/public/styles.css
application/public/app.js
deployment/scripts/common.sh
deployment/scripts/stop.sh
deployment/scripts/before_install.sh
deployment/scripts/install.sh
deployment/scripts/start.sh
deployment/scripts/validate.sh
deployment/scripts/after_allow_traffic.sh
deployment/systemd/releaseguard.service"

    for required in $REQUIRED_PATHS; do
      if [ -f "${STAGING_DIR}/${required}" ]; then
        ok "present: ${required}"
      else
        bad "missing from artifact: ${required}"
      fi
    done

    # The staged tree is what CodeBuild zips, so its appspec.yml must be
    # schema-valid on its own - not merely identical to a valid repository copy.
    validate_appspec "staged artifact" "${STAGING_DIR}/appspec.yml"

    # The artifact must carry exactly the runtime files. CI-only tooling and
    # test helpers never run on the instance, so shipping them would only add
    # attack surface and confuse the deployment review.
    FORBIDDEN_PATHS="
deployment/scripts/package_artifact.sh
deployment/scripts/verify_artifact.sh
deployment/ci
deployment/README.md
deployment/.shellcheckrc
deployment/.gitattributes
application/tests
application/tests/helpers/fault-injector.js
application/README.md
application/node_modules
application/.gitignore
buildspec.yml"

    for forbidden in $FORBIDDEN_PATHS; do
      if [ -e "${STAGING_DIR}/${forbidden}" ]; then
        bad "CI-only or development path in the artifact: ${forbidden}"
      else
        ok "excluded from the artifact: ${forbidden}"
      fi
    done

    # Nothing outside the allowlist may appear. This is the check that catches a
    # future `cp -R` regression before it reaches an EC2 instance.
    unexpected="$(find "$STAGING_DIR" -type f \
      ! -path "${STAGING_DIR}/appspec.yml" \
      ! -path "${STAGING_DIR}/release-manifest.json" \
      ! -path "${STAGING_DIR}/application/*" \
      ! -path "${STAGING_DIR}/deployment/scripts/*" \
      ! -path "${STAGING_DIR}/deployment/systemd/*" \
      -print 2>/dev/null || true)"

    if [ -z "$unexpected" ]; then
      ok "artifact contains only allowlisted top-level paths"
    else
      while IFS= read -r item; do
        bad "unexpected path in artifact: ${item#"${STAGING_DIR}/"}"
      done <<< "$unexpected"
    fi

    # The classic mapping bug: a nested application/application tree.
    if [ -e "${STAGING_DIR}/application/application" ]; then
      bad "artifact contains application/application - appspec would install a nested tree"
    else
      ok "no nested application/application directory"
    fi

    if [ -e "${STAGING_DIR}/application/node_modules" ]; then
      bad "artifact contains application/node_modules"
    else
      ok "no node_modules in the artifact"
    fi

    # Prohibited content.
    prohibited="$(find "$STAGING_DIR" \
      \( -name 'node_modules' -o -name '.git' -o -name '.env' -o -name '.env.*' \
      -o -name '*.zip' -o -name '*.log' -o -name '*.tf' -o -name '*.tfstate*' \
      -o -name '.terraform' -o -name 'terraform.tfvars' -o -name 'tests' \
      -o -name 'coverage' -o -name '.DS_Store' -o -name '*.pem' -o -name '*.key' \
      -o -name '*.p12' -o -name 'buildspec.yml' \) -print 2>/dev/null || true)"

    if [ -z "$prohibited" ]; then
      ok "no prohibited files (node_modules, .git, .env, zips, logs, terraform, tests, keys)"
    else
      while IFS= read -r item; do
        bad "prohibited path in artifact: ${item#"${STAGING_DIR}/"}"
      done <<< "$prohibited"
    fi

    # Secrets scan over the staged text files.
    # The literal words are split with [_] so this scanner does not match its
    # own source; a real credential still matches. grep exit 1 means "clean"
    # and any higher exit means the scan itself failed, which is a build error
    # rather than a pass.
    secrets_status=0
    secrets="$(grep -rInE 'AKIA[0-9A-Z]{16}|aws_secret[_]access_key|BEGIN (RSA|OPENSSH|EC|DSA) PRIVATE KEY|ghp_[A-Za-z0-9]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}' "$STAGING_DIR" 2>/dev/null)" || secrets_status=$?

    if [ "$secrets_status" -gt 1 ]; then
      bad "secret scan could not run (grep exited ${secrets_status})"
    elif [ -z "$secrets" ]; then
      ok "no credential-shaped strings in the artifact"
    else
      while IFS= read -r line; do
        bad "possible secret: ${line#"${STAGING_DIR}/"}"
      done <<< "$secrets"
    fi

    # Release metadata must describe the application actually shipped.
    manifest="${STAGING_DIR}/release-manifest.json"
    if [ -f "$manifest" ]; then
      if node -e '
          const fs = require("node:fs");
          const manifest = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          const pkg = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
          const problems = [];
          if (manifest.version !== pkg.version) {
            problems.push(`manifest version ${manifest.version} != package.json ${pkg.version}`);
          }
          if (!manifest.source || !manifest.source.commit) problems.push("manifest has no source.commit");
          if (!manifest.application) problems.push("manifest has no application name");
          if (problems.length) { console.error(problems.join("; ")); process.exit(1); }
        ' "$manifest" "${STAGING_DIR}/application/package.json" 2>/dev/null; then
        ok "release-manifest.json matches application/package.json and carries source metadata"
      else
        bad "release-manifest.json is inconsistent with application/package.json or lacks source metadata"
      fi
    else
      bad "release-manifest.json is missing from the artifact root"
    fi

    file_count="$(find "$STAGING_DIR" -type f | wc -l | tr -d ' ')"
    total_bytes="$(du -sk "$STAGING_DIR" 2>/dev/null | awk '{print $1}')"
    ok "artifact inventory: ${file_count} files, ${total_bytes} KiB"
  fi
fi

# ---------------------------------------------------------------------------
if [ -n "$ZIP_FILE" ]; then
  section "zip inspection: ${ZIP_FILE}"

  if [ ! -f "$ZIP_FILE" ]; then
    bad "zip file does not exist"
  elif ! command -v python3 >/dev/null 2>&1; then
    bad "python3 is required to inspect the zip"
  else
    if python3 - "$ZIP_FILE" "$HOOK_PATHS" <<'PY'
import sys
import zipfile

zip_path = sys.argv[1]
required_hooks = []
for raw_line in sys.argv[2].splitlines():
    raw_line = raw_line.strip()
    if not raw_line:
        continue
    hook_name, hook_path = raw_line.split("|", 1)
    required_hooks.append((hook_name, hook_path))

with zipfile.ZipFile(zip_path) as archive:
    names = archive.namelist()
    infos = {info.filename: info for info in archive.infolist()}

    problems = []

    if "appspec.yml" not in names:
        problems.append("appspec.yml is not at the archive root")

    nested = [n for n in names if n.lower().endswith(".zip")]
    if nested:
        problems.append(f"nested zip files present: {nested}")

    if any(n.startswith("application/application/") for n in names):
        problems.append("nested application/application tree in the archive")

    for hook_name, path in required_hooks:
        if path not in names:
            problems.append(f"missing {hook_name} script {path}")
        else:
            mode = infos[path].external_attr >> 16
            if not mode & 0o111:
                problems.append(f"{path} is not executable in the archive (mode {oct(mode & 0o777)})")

    for forbidden in ("deployment/scripts/package_artifact.sh",
                      "deployment/scripts/verify_artifact.sh",
                      "application/tests/helpers/fault-injector.js",
                      "buildspec.yml"):
        if forbidden in names:
            problems.append(f"CI-only path packaged into the archive: {forbidden}")

    for required in ("application/package.json", "application/package-lock.json",
                     "application/src/server.js", "release-manifest.json",
                     "deployment/systemd/releaseguard.service"):
        if required not in names:
            problems.append(f"missing {required}")

    top_level = sorted({n.split("/")[0] for n in names})
    print(f"  ok    entries: {len(names)}")
    print(f"  ok    top level: {', '.join(top_level)}")
    print(f"  ok    appspec.yml at archive root: {'appspec.yml' in names}")
    print(f"  ok    nested zips: {len(nested)}")

    if problems:
        for problem in problems:
            print(f"  FAIL  {problem}", file=sys.stderr)
        sys.exit(1)

    print("  ok    hook scripts present and executable in the archive")
    sys.exit(0)
PY
    then
      ok "zip contains the expected deployment archive"
    else
      bad "zip inspection failed"
    fi

    # The archive CodeDeploy actually receives must be schema-valid even when the
    # repository copy is: a stale or hand-edited appspec.yml inside the ZIP would
    # otherwise only surface as a failed deployment on an instance.
    TMP_DIR="$(mktemp -d)"
    if python3 - "$ZIP_FILE" "${TMP_DIR}/appspec.yml" <<'PY'
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    try:
        data = archive.read("appspec.yml")
    except KeyError:
        sys.exit(1)

with open(sys.argv[2], "wb") as handle:
    handle.write(data)
PY
    then
      validate_appspec "zip archive" "${TMP_DIR}/appspec.yml"
    else
      bad "could not extract appspec.yml from the zip for schema validation"
    fi
  fi
fi

# ---------------------------------------------------------------------------
printf '\n[%s] %d problem(s) found\n' "$HOOK_NAME" "$problems"
if [ "$problems" -ne 0 ]; then
  exit 1
fi

printf '[%s] all checks passed\n' "$HOOK_NAME"
