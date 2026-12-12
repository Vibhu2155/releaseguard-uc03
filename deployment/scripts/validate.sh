#!/usr/bin/env bash
#
# CodeDeploy hook: ValidateService
#
# The gate between "the process started" and "the revision is good". A non-zero
# exit here marks the deployment failed, which is what makes CodeDeploy roll
# back to the previous revision instead of shifting traffic onto a broken
# colour. All checks are bounded: a hung app must fail the deployment, not hang
# the deployment group.
#
# Nothing here touches ALB listeners, Auto Scaling Groups or CodeDeploy APIs.
# Rollback orchestration belongs to CodeDeploy.

set -Eeuo pipefail

HOOK_NAME="ValidateService"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
source "${SCRIPT_DIR}/common.sh"

require_systemctl
require_curl

# 15 attempts, each bounded by `curl --max-time 5` plus a 2s sleep, so the worst
# case is 15 x (5 + 2) = 105s. That is still inside the 180s hook timeout and
# longer than systemd's RestartSec, so one crash-restart is survivable. The sleep
# is only reached after a failed attempt, so a healthy app validates immediately.
HEALTH_ATTEMPTS="${VALIDATE_HEALTH_ATTEMPTS:-15}"
HEALTH_INTERVAL_SECONDS="${VALIDATE_HEALTH_INTERVAL_SECONDS:-2}"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/releaseguard-validate.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

HEALTH_BODY="${WORK_DIR}/health.json"
VERSION_BODY="${WORK_DIR}/version.json"
HOME_BODY="${WORK_DIR}/home.html"

# --- Expected release -------------------------------------------------------

[ -f "${APP_DIR}/package.json" ] || fail "${APP_DIR}/package.json is missing"

EXPECTED_VERSION="$(
  node -e 'process.stdout.write(String(require(process.argv[1]).version))' "${APP_DIR}/package.json" 2>/dev/null
)" || fail "could not read the release version from ${APP_DIR}/package.json"

[ -n "$EXPECTED_VERSION" ] || fail "the deployed package.json has no version field"
info "expected release version: ${EXPECTED_VERSION}"

# --- 1. systemd state -------------------------------------------------------

if ! is_service_active; then
  error "diagnostics follow"
  systemctl status "$SERVICE_NAME" --no-pager --lines=30 >&2 || true
  fail "${SERVICE_NAME} is not active"
fi
info "${SERVICE_NAME} is active"

# --- 2. Health endpoint, bounded retries ------------------------------------

health_ok=0
for attempt in $(seq 1 "$HEALTH_ATTEMPTS"); do
  # curl's exit status is expected to fail while the app is still binding the
  # port, so the status code is captured and judged explicitly below.
  http_code="$(curl -sS --max-time 5 -o "$HEALTH_BODY" -w '%{http_code}' "$HEALTH_URL" 2>/dev/null || true)"

  if [ "$http_code" = "200" ] && node -e '
      const fs = require("node:fs");
      const body = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      process.exit(body && body.status === "healthy" ? 0 : 1);
    ' "$HEALTH_BODY" 2>/dev/null; then
    health_ok=1
    info "GET /health returned 200 with status=healthy (attempt ${attempt}/${HEALTH_ATTEMPTS})"
    break
  fi

  sleep "$HEALTH_INTERVAL_SECONDS"
done

if [ "$health_ok" -ne 1 ]; then
  error "diagnostics follow"
  error "last /health status code: ${http_code:-none}"
  error "last /health body: $(head -c 400 "$HEALTH_BODY" 2>/dev/null || echo '<empty>')"
  systemctl status "$SERVICE_NAME" --no-pager --lines=30 >&2 || true
  journalctl -u "$SERVICE_NAME" --no-pager --lines=40 >&2 || true
  [ -f "$LOG_FILE" ] && tail -n 20 "$LOG_FILE" >&2
  fail "GET /health did not report a healthy application within $((HEALTH_ATTEMPTS * (HEALTH_INTERVAL_SECONDS + 5)))s"
fi

# --- 3. Release identity ----------------------------------------------------

version_code="$(curl -sS --max-time 5 -o "$VERSION_BODY" -w '%{http_code}' "$VERSION_URL" 2>/dev/null || true)"
[ "$version_code" = "200" ] || fail "GET /version returned HTTP ${version_code:-none}"

reported_version="$(
  node -e 'process.stdout.write(String(JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8")).version || ""))' "$VERSION_BODY" 2>/dev/null
)" || fail "GET /version did not return parseable JSON"

if [ "$reported_version" != "$EXPECTED_VERSION" ]; then
  fail "GET /version reports '${reported_version}' but the deployed package.json is '${EXPECTED_VERSION}'"
fi
info "GET /version reports ${reported_version} (matches the deployed package.json)"

# --- 4. Homepage ------------------------------------------------------------

home_code="$(curl -sS --max-time 5 -o "$HOME_BODY" -w '%{http_code}' "$HOME_URL" 2>/dev/null || true)"
[ "$home_code" = "200" ] || fail "GET / returned HTTP ${home_code:-none}"

grep -q 'CampusEvents' "$HOME_BODY" || fail "GET / did not return the CampusEvents dashboard"
info "GET / returned the CampusEvents dashboard (HTTP 200)"

# Intentional V3-only failure for the controlled rollback demonstration.
if [ "$EXPECTED_VERSION" = "3.0.0" ]; then
  fail "V3 demonstration: deliberate ValidateService failure for revision ${EXPECTED_VERSION}"
fi

info "validation passed for ${APP_DISPLAY_NAME} ${EXPECTED_VERSION}"
exit 0
