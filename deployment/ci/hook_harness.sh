#!/usr/bin/env bash
#
# CI-only behavioural harness for the CodeDeploy lifecycle hooks.
#
# WHAT THIS IS: an isolated, throwaway copy of the hook scripts with every
# absolute host path rewritten into deployment/build/hook-harness/, plus stub
# `systemctl`, `useradd`, `runuser`, `chown`, `install`, `getent`, `npm` and
# `curl` binaries on PATH. It exercises the real control flow of the hooks -
# fresh-instance paths, ordering assumptions and idempotency - without touching
# /opt, /var/log, /etc/systemd, the local user database or systemd.
#
# The `install` stub is deliberately strict: it rejects -o/-g for an account that
# does not exist, exactly as install(1) does. A silent stub would let a hook that
# assigns directory ownership before creating the service account pass here and
# then fail on the first green EC2 instance (that defect shipped once already).
#
# WHAT THIS IS NOT: evidence that a deployment works on Amazon Linux 2023.
# systemd, the CodeDeploy agent, real npm registry access and real file ownership
# are all stubbed, so a green run here only proves the script logic is coherent.
#
# Not shipped to EC2: deployment/ci/ is excluded from the artifact.
#
# Usage: bash deployment/ci/hook_harness.sh
#
#   bash deployment/ci/hook_harness.sh --legacy-ordering
#     Re-creates the pre-fix ordering defect (ensure_dir before ensure_group) in
#     the isolated copy only, to prove the regression check actually fails on it.
#     This mode is EXPECTED to exit non-zero.
#
# ShellCheck: SC2015 is disabled because pass() always returns 0, so
# `test && pass ... || fail_case ...` is a safe if/else in this file.
# shellcheck disable=SC2015

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
HARNESS="${REPO_ROOT}/deployment/build/hook-harness"
BIN="${HARNESS}/bin"
SCRIPTS="${HARNESS}/bundle/deployment/scripts"

failures=0
pass() { printf '  PASS  %s\n' "$*"; }
fail_case() {
  printf '  FAIL  %s\n' "$*" >&2
  failures=$((failures + 1))
}

case "$HARNESS" in
  "${REPO_ROOT}/deployment/build/hook-harness") ;;
  *) printf 'refusing to operate on an unexpected harness path: %s\n' "$HARNESS" >&2; exit 2 ;;
esac

rm -rf "$HARNESS"
mkdir -p "$BIN" "$SCRIPTS" "${HARNESS}/etc/systemd/system" "${HARNESS}/state"

# --- Optional: reproduce the original ordering defect ------------------------

LEGACY_ORDERING=0
for arg in "$@"; do
  case "$arg" in
    --legacy-ordering) LEGACY_ORDERING=1 ;;
    *) printf 'unknown argument: %s\n' "$arg" >&2; exit 2 ;;
  esac
done

# --- Isolated copy of the hooks ----------------------------------------------

cp "${REPO_ROOT}/deployment/scripts/"*.sh "$SCRIPTS/"

if [ "$LEGACY_ORDERING" -eq 1 ]; then
  printf '[hook_harness] LEGACY SIMULATION: premature ensure_dir before ensure_group\n'
  awk '/^ensure_group$/ && !done {
         print "ensure_dir \"$STATE_DIR\" \"$SERVICE_USER\" \"$SERVICE_GROUP\" 0750"
         done = 1
       }
       { print }' "${SCRIPTS}/before_install.sh" > "${SCRIPTS}/before_install.legacy"
  mv "${SCRIPTS}/before_install.legacy" "${SCRIPTS}/before_install.sh"
  chmod 0755 "${SCRIPTS}/before_install.sh"
fi
mkdir -p "${HARNESS}/bundle/deployment/systemd"
cp "${REPO_ROOT}/deployment/systemd/releaseguard.service" \
  "${HARNESS}/bundle/deployment/systemd/releaseguard.service"

# Rewrite the absolute contract paths so the hooks operate inside the harness.
# The Node.js candidates are redirected to a symlink in the stub PATH, because a
# developer machine has no system-wide /usr/bin/node.
sed -i \
  -e "s|/opt/uc03-app|${HARNESS}/opt/uc03-app|g" \
  -e "s|/opt/releaseguard|${HARNESS}/opt/releaseguard|g" \
  -e "s|/var/log/releaseguard|${HARNESS}/var/log/releaseguard|g" \
  -e "s|/var/lib/releaseguard|${HARNESS}/var/lib/releaseguard|g" \
  -e "s|/var/cache/releaseguard|${HARNESS}/var/cache/releaseguard|g" \
  -e "s|/etc/systemd/system|${HARNESS}/etc/systemd/system|g" \
  -e "s|/usr/local/bin/node|${BIN}/node|g" \
  -e "s|/usr/bin/node|${BIN}/node|g" \
  "$SCRIPTS/common.sh"

# --- Stub binaries ------------------------------------------------------------

ln -s "$(command -v node)" "${BIN}/node"

cat > "${BIN}/id" <<'STUB'
#!/usr/bin/env bash
# The hooks only ask for the effective uid or a user's uid.
if [ "${1:-}" = "-u" ] && [ "$#" -eq 1 ]; then echo 0; exit 0; fi
if [ "${1:-}" = "-u" ]; then echo 1000; exit 0; fi
exec /usr/bin/id "$@"
STUB

cat > "${BIN}/systemctl" <<'STUB'
#!/usr/bin/env bash
state="${HARNESS_STATE}/service.state"
case "${1:-}" in
  daemon-reload|enable) exit 0 ;;
  is-active) [ "$(cat "$state" 2>/dev/null)" = "active" ] && exit 0; exit 3 ;;
  stop) echo "inactive" > "$state"; exit 0 ;;
  restart|start) echo "active" > "$state"; exit 0 ;;
  status) echo "stub: releaseguard.service active"; exit 0 ;;
  *) exit 0 ;;
esac
STUB

cat > "${BIN}/useradd" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "${HARNESS_STATE}/useradd.log"
echo "useradd ${!#}" >> "${HARNESS_STATE}/order.log"
name="${!#}"
echo "${name}:x:999:999::/:/sbin/nologin" >> "${HARNESS_STATE}/passwd"
STUB

cat > "${BIN}/groupadd" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "${HARNESS_STATE}/groupadd.log"
echo "groupadd ${!#}" >> "${HARNESS_STATE}/order.log"
echo "${!#}:x:999:" >> "${HARNESS_STATE}/group"
STUB

cat > "${BIN}/getent" <<'STUB'
#!/usr/bin/env bash
# getent passwd|group NAME
[ "$#" -eq 2 ] || exit 2
grep -q "^${2}:" "${HARNESS_STATE}/${1}" 2>/dev/null
STUB

cat > "${BIN}/chown" <<'STUB'
#!/usr/bin/env bash
# Ownership cannot be changed without root; record it and succeed.
echo "chown $*" >> "${HARNESS_STATE}/chown.log"
exit 0
STUB

cat > "${BIN}/install" <<'STUB'
#!/usr/bin/env bash
# Covers the two forms the hooks use:
#   install -d -o OWNER -g GROUP -m MODE DIR    (common.sh ensure_dir)
#   install -o OWNER -g GROUP -m MODE SRC DST   (the log file)
# Ownership is recorded rather than applied, but a nonexistent user or group is
# rejected the way install(1) rejects it, so a hook that assigns ownership to an
# account it has not created yet fails here instead of on a real instance.
dir_mode=0
owner=""
group=""
targets=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    -d) dir_mode=1; shift ;;
    -o) owner="$2"; shift 2 ;;
    -g) group="$2"; shift 2 ;;
    -m) shift 2 ;;
    *) targets+=("$1"); shift ;;
  esac
done

account_exists() {  # account_exists passwd|group NAME
  [ "$2" = "root" ] && return 0
  grep -q "^${2}:" "${HARNESS_STATE}/$1" 2>/dev/null
}

if [ -n "$owner" ] && ! account_exists passwd "$owner"; then
  echo "install: invalid user '$owner'" >&2
  exit 1
fi
if [ -n "$group" ] && ! account_exists group "$group"; then
  echo "install: invalid group '$group'" >&2
  exit 1
fi

echo "install dir=${dir_mode} path=${targets[0]:-} owner=${owner:-none} group=${group:-none}" \
  >> "${HARNESS_STATE}/order.log"

if [ "$dir_mode" -eq 1 ]; then
  mkdir -p "${targets[0]}"
else
  cp "${targets[0]}" "${targets[1]}"
fi
STUB

cat > "${BIN}/runuser" <<'STUB'
#!/usr/bin/env bash
# runuser -u USER -- env ... bash -c '...'
[ "${1:-}" = "-u" ] && shift 2
[ "${1:-}" = "--" ] && shift
exec "$@"
STUB

cat > "${BIN}/npm" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = "--version" ]; then echo "10.9.9"; exit 0; fi
# npm ci --omit=dev: create the two runtime dependencies install.sh asserts on.
if [ "${1:-}" = "ci" ]; then
  mkdir -p node_modules/express node_modules/helmet
  echo "stub npm ci in $(pwd)" >> "${HARNESS_STATE}/npm.log"
  exit 0
fi
exit 0
STUB

cat > "${BIN}/curl" <<'STUB'
#!/usr/bin/env bash
# curl -sS --max-time N -o FILE -w '%{http_code}' URL
out=""
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    --max-time|-w) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done

version="$(node -p "require('${HARNESS_STATE}/app/package.json').version" 2>/dev/null || echo 0.0.0)"

case "$url" in
  */health) body='{"status":"healthy"}'; code=200 ;;
  */version) body="{\"version\":\"${version}\",\"application\":\"CampusEvents\"}"; code=200 ;;
  */) body='<html><title>CampusEvents</title></html>'; code=200 ;;
  *) body='not found'; code=404 ;;
esac

[ -n "$out" ] && printf '%s' "$body" > "$out"
printf '%s' "$code"
STUB

chmod 0755 "${BIN}"/*

# --- Scenario driver ----------------------------------------------------------

export HARNESS_STATE="${HARNESS}/state"
export PATH="${BIN}:${PATH}"
APP="${HARNESS}/opt/uc03-app"
UNIT="${HARNESS}/etc/systemd/system/releaseguard.service"

run_hook() {
  local hook="$1"
  shift
  ( cd / && bash "${SCRIPTS}/${hook}" "$@" )
}

printf '\n[hook_harness] fresh instance: nothing installed yet\n'

if run_hook stop.sh > "${HARNESS}/stop-fresh.log" 2>&1; then
  pass "stop.sh exits 0 on a fresh instance (no unit file)"
else
  fail_case "stop.sh failed on a fresh instance"
fi

if run_hook before_install.sh > "${HARNESS}/before-fresh.log" 2>&1; then
  pass "before_install.sh succeeds before any revision is on disk"
  [ -d "$APP" ] && pass "before_install.sh created the application root" \
    || fail_case "before_install.sh did not create ${APP}"
  [ -f "${HARNESS}/var/log/releaseguard/application.log" ] \
    && pass "before_install.sh created the log file" \
    || fail_case "before_install.sh did not create the log file"
  grep -q releaseguard "${HARNESS}/state/useradd.log" \
    && pass "before_install.sh created the releaseguard service account" \
    || fail_case "before_install.sh did not create the service account"
else
  fail_case "before_install.sh failed on a fresh instance"
fi

if run_hook install.sh > "${HARNESS}/install-early.log" 2>&1; then
  fail_case "install.sh must fail when the revision has not been copied yet"
else
  pass "install.sh fails cleanly when the Install event has not run (no package.json)"
fi

printf '\n[hook_harness] replacement deployment: Install event copies the revision\n'

# --legacy-ordering aborts before_install.sh before it creates the application
# root, so the directory is created here rather than assumed.
mkdir -p "$APP"
cp "${REPO_ROOT}/application/package.json" "${APP}/package.json"
cp "${REPO_ROOT}/application/package-lock.json" "${APP}/package-lock.json"
cp -R "${REPO_ROOT}/application/src" "${APP}/src"
cp -R "${REPO_ROOT}/application/public" "${APP}/public"

# The Install event also copies the `deployment/` mapping. Doing it here (and not
# earlier) keeps the ordering honest: BeforeInstall above ran with no bundle on
# disk, exactly as it does on a fresh instance.
mkdir -p "${HARNESS}/opt/releaseguard"
cp -R "${HARNESS}/bundle/deployment" "${HARNESS}/opt/releaseguard/deployment"

mkdir -p "${HARNESS_STATE}/app"
cp "${REPO_ROOT}/application/package.json" "${HARNESS_STATE}/app/package.json"

if run_hook install.sh > "${HARNESS}/install.log" 2>&1; then
  pass "install.sh succeeds once the revision is present"
  [ -f "$UNIT" ] && pass "install.sh installed the systemd unit" \
    || fail_case "install.sh did not install the systemd unit"
  [ -d "${APP}/node_modules/express" ] && pass "install.sh ran npm ci (stub) and found express" \
    || fail_case "install.sh did not produce node_modules"
else
  fail_case "install.sh failed on a replacement deployment"
  sed -n '1,20p' "${HARNESS}/install.log" >&2
fi

if run_hook start.sh > "${HARNESS}/start.log" 2>&1; then
  pass "start.sh reports the service active"
else
  fail_case "start.sh failed"
fi

if run_hook validate.sh > "${HARNESS}/validate.log" 2>&1; then
  pass "validate.sh accepts health, version and homepage"
else
  fail_case "validate.sh rejected a healthy application"
  sed -n '1,20p' "${HARNESS}/validate.log" >&2
fi

printf '\n[hook_harness] idempotency: run every hook a second time\n'

if run_hook before_install.sh > "${HARNESS}/before-second.log" 2>&1 &&
  run_hook install.sh > "${HARNESS}/install-second.log" 2>&1 &&
  run_hook start.sh > "${HARNESS}/start-second.log" 2>&1 &&
  run_hook validate.sh > "${HARNESS}/validate-second.log" 2>&1 &&
  run_hook stop.sh > "${HARNESS}/stop-second.log" 2>&1; then
  pass "the full hook sequence is idempotent on a second run"
else
  fail_case "a hook failed on the second run"
fi

if [ "$(grep -c releaseguard "${HARNESS}/state/useradd.log" 2>/dev/null || echo 0)" -eq 1 ]; then
  pass "the service account is created exactly once"
else
  fail_case "the service account creation is not idempotent"
fi

printf '\n[hook_harness] regression: account exists before directory ownership\n'

# A brand-new instance has no releaseguard account. Point the stubs at an empty
# user database so the hooks see exactly that, then re-run BeforeInstall.
REGRESSION_STATE="${HARNESS}/state-regression"
rm -rf "$REGRESSION_STATE"
mkdir -p "$REGRESSION_STATE"

if HARNESS_STATE="$REGRESSION_STATE" run_hook before_install.sh \
  > "${HARNESS}/before-regression.log" 2>&1; then
  pass "before_install.sh succeeds when the service account does not exist yet"
else
  fail_case "before_install.sh failed on an instance without the service account"
  sed -n '1,12p' "${HARNESS}/before-regression.log" >&2
fi

# Independent of the stub's exit code: the recorded operation order must show the
# account being created before the first releaseguard-owned install -d.
if [ -f "${REGRESSION_STATE}/order.log" ]; then
  first_account="$(awk '/^(groupadd|useradd) /{print NR; exit}' "${REGRESSION_STATE}/order.log")"
  first_owned="$(awk '/owner=releaseguard/{print NR; exit}' "${REGRESSION_STATE}/order.log")"

  if [ -n "$first_account" ] && [ -n "$first_owned" ] && [ "$first_account" -lt "$first_owned" ]; then
    pass "ordering: account created (order.log:${first_account}) before the first owned directory (order.log:${first_owned})"
  else
    fail_case "ordering: directory ownership was assigned before the service account was created"
  fi
else
  fail_case "ordering: the harness recorded no operations to compare"
fi

printf '\n[hook_harness] post-traffic lifecycle: the V3 revision reaches AfterAllowTraffic\n'

# The idempotency scenario above ends with stop.sh, so the service is inactive.
# Re-run ApplicationStart to reproduce the real order for these scenarios:
# ApplicationStart -> ValidateService -> AllowTraffic -> AfterAllowTraffic.
if run_hook start.sh > "${HARNESS}/start-post-traffic.log" 2>&1; then
  pass "start.sh re-activates the service for the post-traffic scenarios"
else
  fail_case "start.sh could not re-activate the service for the post-traffic scenarios"
fi

# The repository's own application/package.json is 3.0.0, so this scenario runs
# against the real V3 release identity rather than a hand-written fixture.
if run_hook validate.sh > "${HARNESS}/validate-v3.log" 2>&1; then
  pass "V3 ValidateService exits 0 (normal pre-traffic validation, no deliberate failure)"
else
  fail_case "V3 ValidateService rejected a healthy application"
  sed -n '1,20p' "${HARNESS}/validate-v3.log" >&2
fi

# A non-zero exit is the POINT of this hook, so the status is asserted rather
# than allowed to propagate: an intentional failure that escaped as a harness
# failure would make this file unusable in CI.
aat_v3_status=0
run_hook after_allow_traffic.sh > "${HARNESS}/after-allow-traffic-v3.log" 2>&1 || aat_v3_status=$?
if [ "$aat_v3_status" -eq 1 ] &&
  grep -qF 'V3 demonstration: deliberate AfterAllowTraffic failure for revision 3.0.0' \
    "${HARNESS}/after-allow-traffic-v3.log"; then
  pass "V3 AfterAllowTraffic exits 1 with the deliberate post-traffic diagnostic"
else
  fail_case "V3 AfterAllowTraffic did not fail as designed (exit ${aat_v3_status})"
  sed -n '1,20p' "${HARNESS}/after-allow-traffic-v3.log" >&2
fi

printf '\n[hook_harness] post-traffic lifecycle: a V2 revision must pass both hooks\n'

# 2.0.0 is the release an automatic rollback returns to, so the same hook has to
# be a no-op for it. The fixture is written into both package.json copies the
# harness uses: APP_DIR (what the hooks read) and HARNESS_STATE/app (what the
# curl stub reports as the served version).
node -e '
  const fs = require("node:fs");
  const pkg = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  pkg.version = "2.0.0";
  fs.writeFileSync(process.argv[2], JSON.stringify(pkg, null, 2) + "\n");
' "${REPO_ROOT}/application/package.json" "${HARNESS}/v2-package.json"

cp "${HARNESS}/v2-package.json" "${APP}/package.json"
cp "${HARNESS}/v2-package.json" "${HARNESS_STATE}/app/package.json"

if run_hook validate.sh > "${HARNESS}/validate-v2.log" 2>&1; then
  pass "V2 ValidateService exits 0"
else
  fail_case "V2 ValidateService rejected a healthy 2.0.0 release"
  sed -n '1,20p' "${HARNESS}/validate-v2.log" >&2
fi

aat_v2_status=0
run_hook after_allow_traffic.sh > "${HARNESS}/after-allow-traffic-v2.log" 2>&1 || aat_v2_status=$?
if [ "$aat_v2_status" -ne 0 ]; then
  fail_case "V2 AfterAllowTraffic exited ${aat_v2_status}; a rollback target must pass this hook"
  sed -n '1,20p' "${HARNESS}/after-allow-traffic-v2.log" >&2
elif grep -qF 'V3 demonstration' "${HARNESS}/after-allow-traffic-v2.log"; then
  fail_case "the deliberate V3 failure fired for a 2.0.0 release"
else
  pass "V2 AfterAllowTraffic exits 0 and never reports the deliberate V3 failure"
fi

printf '\n[hook_harness] post-traffic lifecycle: invalid release identity is not the V3 failure\n'

mv "${APP}/package.json" "${APP}/package.json.hidden"
missing_status=0
run_hook after_allow_traffic.sh > "${HARNESS}/after-allow-traffic-missing.log" 2>&1 || missing_status=$?
mv "${APP}/package.json.hidden" "${APP}/package.json"

if [ "$missing_status" -eq 1 ] &&
  grep -qF 'is missing; the installed release identity cannot be read' \
    "${HARNESS}/after-allow-traffic-missing.log"; then
  pass "a missing package.json exits 1 with a release-identity diagnostic"
else
  fail_case "a missing package.json did not produce the expected diagnostic (exit ${missing_status})"
  sed -n '1,20p' "${HARNESS}/after-allow-traffic-missing.log" >&2
fi

printf '{ "name": "campusevents", "version": ' > "${APP}/package.json"
invalid_status=0
run_hook after_allow_traffic.sh > "${HARNESS}/after-allow-traffic-invalid.log" 2>&1 || invalid_status=$?
cp "${REPO_ROOT}/application/package.json" "${APP}/package.json"
cp "${REPO_ROOT}/application/package.json" "${HARNESS_STATE}/app/package.json"

if [ "$invalid_status" -eq 1 ] &&
  grep -qF 'the installed release identity is invalid' \
    "${HARNESS}/after-allow-traffic-invalid.log"; then
  pass "an unreadable package.json exits 1 with a release-identity diagnostic"
else
  fail_case "an unreadable package.json did not produce the expected diagnostic (exit ${invalid_status})"
  sed -n '1,20p' "${HARNESS}/after-allow-traffic-invalid.log" >&2
fi

# Neither metadata case may be reported as the deliberate V3 failure: that would
# make a genuinely broken install look intentional in the deployment log.
if grep -qF 'V3 demonstration' "${HARNESS}/after-allow-traffic-missing.log" ||
  grep -qF 'V3 demonstration' "${HARNESS}/after-allow-traffic-invalid.log"; then
  fail_case "an invalid release identity was reported as the deliberate V3 failure"
else
  pass "invalid release metadata never reports the deliberate V3 failure"
fi

printf '\n[hook_harness] %d failure(s)\n' "$failures"
[ "$failures" -eq 0 ] || exit 1
printf '[hook_harness] all mocked lifecycle scenarios passed\n'
