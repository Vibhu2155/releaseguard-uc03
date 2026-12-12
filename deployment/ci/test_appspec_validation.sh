#!/usr/bin/env bash
#
# Regression tests for the AppSpec schema gate.
#
# Background: deployment d-207QKN66M failed on both instances in BeforeInstall
# with "permissions[0].type: invalid type: string 'file', expected a sequence".
# `type: file` is valid YAML, so only a schema-aware validator catches it. These
# tests prove the gate rejects that defect and every near-miss, and that it still
# accepts the corrected AppSpec.
#
# Everything runs against throwaway fixtures in a temp directory. The real
# appspec.yml, the staged artifact and the packaged zip are never modified.
#
# Requires: python3 + PyYAML (the validator's CI dependency), git (for the
# historical fixture), zip/unzip not required (python3 builds the test archives).
#
# Usage: bash deployment/ci/test_appspec_validation.sh
# Exit codes: 0 = every case behaved as expected, 1 = at least one case did not.

set -Eeuo pipefail

HOOK_NAME="appspec-regression"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"

VALIDATOR="${SCRIPT_DIR}/validate_appspec.py"
VERIFIER="${REPO_ROOT}/deployment/scripts/verify_artifact.sh"
APPSPEC="${REPO_ROOT}/appspec.yml"

WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

passed=0
failed=0

ok() { printf '  ok    %s\n' "$*"; passed=$((passed + 1)); }
bad() {
  printf '  FAIL  %s\n' "$*" >&2
  failed=$((failed + 1))
}

section() { printf '\n[%s] %s\n' "$HOOK_NAME" "$*"; }

[ -f "$VALIDATOR" ] || { printf 'validator missing: %s\n' "$VALIDATOR" >&2; exit 1; }
[ -f "$APPSPEC" ] || { printf 'appspec missing: %s\n' "$APPSPEC" >&2; exit 1; }

# --- Fixture construction ----------------------------------------------------
#
# Each mutation is applied to the CURRENT appspec.yml, so the fixtures track the
# real file instead of duplicating it. Only the targeted bytes change.
make_fixture() {
  local kind="$1" out="$2"
  python3 - "$APPSPEC" "$out" "$kind" <<'PY'
import sys

source, target, kind = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(source, encoding="utf-8").read()

first_file = "    type:\n      - file\n"
second_file = "    type:\n      - file\n"
directory = "    type:\n      - directory\n"

def replace_nth(haystack, needle, replacement, occurrence):
    """Replace the nth (1-based) occurrence of needle, or raise."""
    start = 0
    for _ in range(occurrence):
        index = haystack.find(needle, start)
        if index < 0:
            raise SystemExit(f"fixture {kind}: pattern not found: {needle!r}")
        start = index + len(needle)
    return haystack[:index] + replacement + haystack[start:]

if kind == "scalar-first":
    text = replace_nth(text, first_file, "    type: file\n", 1)
elif kind == "scalar-second":
    text = replace_nth(text, second_file, "    type: file\n", 2)
elif kind == "scalar-third":
    text = replace_nth(text, directory, "    type: directory\n", 1)
elif kind == "unsupported":
    text = text.replace("      - file\n", "      - socket\n", 1)
elif kind == "empty":
    text = replace_nth(text, first_file, "    type: []\n", 1)
elif kind == "missing-object":
    # Drop the `object` key from entry 0 while keeping the document parseable.
    text = text.replace(
        '  - object: /opt/releaseguard/deployment/scripts\n    pattern: "*.sh"\n',
        '  - pattern: "*.sh"\n',
        1,
    )
elif kind == "scalar-section":
    # Replace the whole permissions block with a scalar: valid YAML, wrong shape.
    start = text.index("permissions:\n")
    end = text.index("hooks:\n")
    text = text[:start] + "permissions: /opt/uc03-app\n\n" + text[end:]
elif kind == "timeout-too-large":
    # One entry above the 3600-second per-entry cap.
    text = text.replace("      timeout: 60\n", "      timeout: 3601\n", 1)
elif kind == "timeout-total":
    # Two legal entries whose sum exceeds the 3600-second per-EVENT cap.
    text = text.replace(
        "    - location: deployment/scripts/stop.sh\n"
        "      timeout: 60\n"
        "      runas: root\n",
        "    - location: deployment/scripts/stop.sh\n"
        "      timeout: 60\n"
        "      runas: root\n"
        "    - location: deployment/scripts/stop.sh\n"
        "      timeout: 3600\n"
        "      runas: root\n",
        1,
    )
elif kind == "timeout-defaults":
    # Two entries that declare no timeout at all: the 3600 s default applies to
    # each of them, so the event budget is 7200 s before either script runs.
    text = text.replace(
        "    - location: deployment/scripts/stop.sh\n"
        "      timeout: 60\n"
        "      runas: root\n",
        "    - location: deployment/scripts/stop.sh\n"
        "      runas: root\n"
        "    - location: deployment/scripts/stop.sh\n"
        "      runas: root\n",
        1,
    )
else:
    raise SystemExit(f"unknown fixture kind: {kind}")

open(target, "w", encoding="utf-8", newline="\n").write(text)
PY
}

# --- Assertions --------------------------------------------------------------

# expect_pass <label> <file>
expect_pass() {
  local label="$1" file="$2" status=0 output
  output="$(python3 "$VALIDATOR" "$file" 2>&1)" || status=$?
  if [ "$status" -eq 0 ]; then
    ok "accepts ${label}"
  else
    bad "expected acceptance for ${label} (exit ${status})"
    printf '%s\n' "$output" >&2
  fi
}

# expect_fail <label> <file> <expected substring in the diagnostic>
expect_fail() {
  local label="$1" file="$2" needle="$3" status=0 output
  output="$(python3 "$VALIDATOR" "$file" 2>&1)" || status=$?
  if [ "$status" -eq 0 ]; then
    bad "expected rejection for ${label}, but the validator accepted it"
    return 0
  fi
  if printf '%s' "$output" | grep -qF -- "$needle"; then
    ok "rejects ${label} (diagnostic names the defect)"
  else
    bad "rejects ${label} but the diagnostic lacks '${needle}'"
    printf '%s\n' "$output" >&2
  fi
}

# --- 1. The corrected AppSpec passes ----------------------------------------
section "positive control"
expect_pass "the corrected repository appspec.yml" "$APPSPEC"

# --- 2. The AppSpec from the failed deployment fails ------------------------
section "historical failure (commit 60b0ed5)"
ORIGINAL="${WORK}/appspec-60b0ed5.yml"
if git -C "$REPO_ROOT" show 60b0ed5:appspec.yml > "$ORIGINAL" 2>/dev/null; then
  ok "fixture source: appspec.yml at commit 60b0ed5 (git history available)"
else
  # A CodePipeline CODE_ZIP source carries no .git directory, so the historical
  # file cannot be read there. Reconstruct the pre-fix shape from the current
  # AppSpec instead of silently dropping the case: three sequences -> scalars,
  # which is exactly the document CodeDeploy rejected.
  python3 - "$APPSPEC" "$ORIGINAL" <<'PY'
import sys

source, target = sys.argv[1], sys.argv[2]
text = open(source, encoding="utf-8").read()

for value in ("file", "directory"):
    text = text.replace(f"    type:\n      - {value}\n", f"    type: {value}\n")

open(target, "w", encoding="utf-8", newline="\n").write(text)
PY
  ok "fixture source: reconstructed pre-fix AppSpec (no git history in this checkout)"
fi
expect_fail "the AppSpec shipped in 60b0ed5" "$ORIGINAL" "permissions[0].type must be a sequence"

# --- 3-5. A scalar type in each of the three entries fails ------------------
section "scalar permissions.type (the P0 defect)"
make_fixture scalar-first "${WORK}/scalar-first.yml"
expect_fail "scalar type in permissions[0]" "${WORK}/scalar-first.yml" "permissions[0].type must be a sequence"

make_fixture scalar-second "${WORK}/scalar-second.yml"
expect_fail "scalar type in permissions[1]" "${WORK}/scalar-second.yml" "permissions[1].type must be a sequence"

make_fixture scalar-third "${WORK}/scalar-third.yml"
expect_fail "scalar type in permissions[2]" "${WORK}/scalar-third.yml" "permissions[2].type must be a sequence"

# --- 6-8. Other schema violations ------------------------------------------
section "sequence content and structure"
make_fixture unsupported "${WORK}/unsupported.yml"
expect_fail "a type sequence containing an unsupported value" "${WORK}/unsupported.yml" "unsupported value 'socket'"

make_fixture empty "${WORK}/empty.yml"
expect_fail "an empty type sequence" "${WORK}/empty.yml" "empty sequence"

make_fixture missing-object "${WORK}/missing-object.yml"
expect_fail "a permissions entry without 'object'" "${WORK}/missing-object.yml" "missing the required 'object' key"

make_fixture scalar-section "${WORK}/scalar-section.yml"
expect_fail "a permissions section that is not a sequence" "${WORK}/scalar-section.yml" "permissions must be a sequence of mappings"

# --- 8b. Lifecycle timeout budget ------------------------------------------
#
# The 3600-second cap is per lifecycle EVENT, not just per entry: several legal
# scripts can still overrun it, and an entry with no `timeout` consumes the
# 3600-second default.
section "lifecycle timeout budget (3600 s per event)"

make_fixture timeout-too-large "${WORK}/timeout-too-large.yml"
expect_fail "a single timeout above the 3600 s cap" "${WORK}/timeout-too-large.yml" "must be between 1 and 3600 seconds"

make_fixture timeout-total "${WORK}/timeout-total.yml"
expect_fail "two legal timeouts whose sum exceeds the per-event cap" "${WORK}/timeout-total.yml" "hooks.ApplicationStop total timeout is 3660s"

make_fixture timeout-defaults "${WORK}/timeout-defaults.yml"
expect_fail "two entries that fall back to the 3600 s default" "${WORK}/timeout-defaults.yml" "hooks.ApplicationStop total timeout is 7200s"

# --- 9. An invalid AppSpec inside a generated ZIP fails ---------------------
section "archive validation"

build_zip() {
  local source_dir="$1" out="$2"
  python3 - "$source_dir" "$out" <<'PY'
import os
import sys
import zipfile

staging, out_path = sys.argv[1], sys.argv[2]

with zipfile.ZipFile(out_path, "w", zipfile.ZIP_DEFLATED) as archive:
    for root, dirs, files in os.walk(staging):
        dirs.sort()
        for name in sorted(files):
            full = os.path.join(root, name)
            arcname = os.path.relpath(full, staging).replace(os.sep, "/")
            info = zipfile.ZipInfo.from_file(full, arcname)
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(full, "rb") as source, archive.open(info, "w") as target:
                target.write(source.read())
PY
}

# A real staging tree is required, so packaging runs first (idempotent).
if ! bash "${REPO_ROOT}/deployment/scripts/package_artifact.sh" >"${WORK}/package.log" 2>&1; then
  bad "could not stage the artifact, so archive validation was not exercised"
else
  STAGING="${REPO_ROOT}/deployment/build/staging"

  # Positive control: the untouched archive must pass, otherwise a failure below
  # could be blamed on something other than the appspec.yml swap.
  cp -R "$STAGING" "${WORK}/zip-good"
  build_zip "${WORK}/zip-good" "${WORK}/good.zip"
  status=0
  output="$(bash "$VERIFIER" --zip "${WORK}/good.zip" 2>&1)" || status=$?
  if [ "$status" -eq 0 ]; then
    ok "accepts a zip built from the valid staging tree"
  else
    bad "rejected a zip built from the valid staging tree (exit ${status})"
    printf '%s\n' "$output" >&2
  fi

  # Negative case: identical archive except appspec.yml carries the P0 defect.
  cp -R "$STAGING" "${WORK}/zip-bad"
  make_fixture scalar-first "${WORK}/zip-bad/appspec.yml"
  build_zip "${WORK}/zip-bad" "${WORK}/bad.zip"
  status=0
  output="$(bash "$VERIFIER" --zip "${WORK}/bad.zip" 2>&1)" || status=$?
  if [ "$status" -eq 0 ]; then
    bad "accepted a zip whose appspec.yml has a scalar permissions.type"
  elif printf '%s' "$output" | grep -qF "AppSpec schema invalid (zip archive)"; then
    ok "rejects a zip whose appspec.yml has a scalar permissions.type"
  else
    bad "rejected the bad zip for an unrelated reason (no zip-archive schema diagnostic)"
    printf '%s\n' "$output" >&2
  fi
fi

# --- Summary ----------------------------------------------------------------
printf '\n[%s] %d passed, %d failed\n' "$HOOK_NAME" "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
  exit 1
fi
printf '[%s] all regression cases behaved as expected\n' "$HOOK_NAME"
