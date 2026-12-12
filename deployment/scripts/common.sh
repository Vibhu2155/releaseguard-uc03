#!/usr/bin/env bash
#
# Shared deployment contract for the ReleaseGuard UC03 CodeDeploy hooks.
#
# This file is sourced, never executed:
#   source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/common.sh"
#
# Everything here mirrors the Master Chat approved deployment contract:
#   Amazon Linux 2023, x86_64, Node.js 22.x, service user/group releaseguard,
#   application root /opt/uc03-app, port 8080, log /var/log/releaseguard/application.log
#
# Keep this file LF-only. CRLF breaks bash on Linux with "\r: command not found".

# Every constant below is consumed by the hook scripts that source this file,
# so "appears unused" is expected when ShellCheck analyses this file alone.
# shellcheck disable=SC2034

if [ "${RELEASEGUARD_COMMON_SOURCED:-0}" = "1" ]; then
  return 0
fi
RELEASEGUARD_COMMON_SOURCED=1

# --- Deployment contract -----------------------------------------------------

readonly APP_DISPLAY_NAME="CampusEvents"
readonly SERVICE_NAME="releaseguard.service"
readonly SERVICE_USER="releaseguard"
readonly SERVICE_GROUP="releaseguard"

readonly APP_DIR="/opt/uc03-app"
readonly APP_ENTRYPOINT="src/server.js"

readonly DEPLOY_ROOT="/opt/releaseguard"
readonly DEPLOY_DIR="${DEPLOY_ROOT}/deployment"

readonly UNIT_FILE="/etc/systemd/system/${SERVICE_NAME}"

readonly LOG_DIR="/var/log/releaseguard"
readonly LOG_FILE="${LOG_DIR}/application.log"

# Writable, instance-local scratch space for the service account. Nothing the
# application needs to survive a replacement instance is stored here.
readonly STATE_DIR="/var/lib/releaseguard"
readonly NPM_CACHE_DIR="/var/cache/releaseguard/npm"

readonly APP_PORT="8080"
readonly APP_HOST="0.0.0.0"
readonly NODE_MAJOR_REQUIRED="22"

readonly HEALTH_URL="http://127.0.0.1:${APP_PORT}/health"
readonly VERSION_URL="http://127.0.0.1:${APP_PORT}/version"
readonly HOME_URL="http://127.0.0.1:${APP_PORT}/"

# --- Logging -----------------------------------------------------------------
# Plain text on purpose: CodeDeploy captures stdout/stderr into its own
# deployment log. The application itself logs structured JSON separately.

_timestamp() { date -u '+%Y-%m-%dT%H:%M:%SZ'; }

info() { printf '%s INFO  [%s] %s\n' "$(_timestamp)" "${HOOK_NAME:-hook}" "$*"; }
warn() { printf '%s WARN  [%s] %s\n' "$(_timestamp)" "${HOOK_NAME:-hook}" "$*" >&2; }
error() { printf '%s ERROR [%s] %s\n' "$(_timestamp)" "${HOOK_NAME:-hook}" "$*" >&2; }

# Prints the message and aborts the hook. CodeDeploy marks the deployment
# failed (and therefore rolls back) when a hook exits non-zero.
fail() {
  error "$*"
  exit 1
}

# --- Guards ------------------------------------------------------------------

require_root() {
  if [ "$(id -u)" -ne 0 ]; then
    fail "this hook must run as root (CodeDeploy runas: root); current uid is $(id -u)"
  fi
}

require_systemctl() {
  command -v systemctl >/dev/null 2>&1 || fail "systemctl not found: this host is not running systemd"
}

# systemctl is-active exits non-zero when the unit is inactive, so it must never
# be called bare under 'set -e'.
is_service_active() {
  systemctl is-active --quiet "$SERVICE_NAME"
}

service_unit_installed() {
  [ -f "$UNIT_FILE" ]
}

# --- Prerequisites -----------------------------------------------------------

# Validates the Node.js runtime the unit will actually pick up.
# ExecStart uses '/usr/bin/env node', i.e. systemd's default PATH, so the
# binary must live in /usr/bin or /usr/local/bin (dnf/RPM and NodeSource both
# do). An nvm-only install is not visible to systemd and is rejected loudly
# instead of failing later with a cryptic status=203/EXEC.
require_node_22() {
  local candidate="" version="" major=""

  for candidate in /usr/local/bin/node /usr/bin/node; do
    if [ -x "$candidate" ]; then
      version="$("$candidate" --version 2>/dev/null || true)"
      major="${version#v}"
      major="${major%%.*}"

      if [ "$major" = "$NODE_MAJOR_REQUIRED" ]; then
        info "runtime ok: ${candidate} ${version}"
        return 0
      fi

      fail "${candidate} is ${version:-unknown}, but Node.js ${NODE_MAJOR_REQUIRED}.x is required"
    fi
  done

  fail "no Node.js binary at /usr/bin/node or /usr/local/bin/node (found none); install Node.js ${NODE_MAJOR_REQUIRED}.x system-wide"
}

require_npm() {
  command -v npm >/dev/null 2>&1 || fail "npm not found on PATH; it is required for 'npm ci --omit=dev' during deployment"
  info "npm $(npm --version)"
}

require_curl() {
  command -v curl >/dev/null 2>&1 || fail "curl not found; ValidateService needs it to probe /health"
}

# --- Service account ---------------------------------------------------------

ensure_group() {
  if getent group "$SERVICE_GROUP" >/dev/null 2>&1; then
    info "group ${SERVICE_GROUP} already exists"
    return 0
  fi

  groupadd --system "$SERVICE_GROUP" || fail "could not create group ${SERVICE_GROUP}"
  info "created system group ${SERVICE_GROUP}"
}

ensure_user() {
  if getent passwd "$SERVICE_USER" >/dev/null 2>&1; then
    if [ "$(id -u "$SERVICE_USER")" -eq 0 ]; then
      fail "user ${SERVICE_USER} exists but is root; the application must not run privileged"
    fi

    info "user ${SERVICE_USER} already exists (uid $(id -u "$SERVICE_USER"))"
    return 0
  fi

  useradd \
    --system \
    --gid "$SERVICE_GROUP" \
    --home-dir "$STATE_DIR" \
    --no-create-home \
    --shell /sbin/nologin \
    --comment "ReleaseGuard UC03 application service account" \
    "$SERVICE_USER" || fail "could not create user ${SERVICE_USER}"

  info "created system user ${SERVICE_USER}"
}

# --- Filesystem --------------------------------------------------------------

# install -d is idempotent: it sets mode/owner on an existing directory too.
ensure_dir() {
  local path="$1" owner="$2" group="$3" mode="$4"

  install -d -o "$owner" -g "$group" -m "$mode" "$path" \
    || fail "could not create or fix ownership of ${path}"
}

# --- Running commands as the unprivileged service account --------------------

run_as_service_user() {
  local command="$1"

  if command -v runuser >/dev/null 2>&1; then
    runuser -u "$SERVICE_USER" -- \
      env HOME="$STATE_DIR" npm_config_cache="$NPM_CACHE_DIR" PATH="$PATH" \
      bash -c "$command"
    return $?
  fi

  if command -v su >/dev/null 2>&1; then
    su -s /bin/bash -c "HOME='${STATE_DIR}' npm_config_cache='${NPM_CACHE_DIR}' PATH='${PATH}' ${command}" "$SERVICE_USER"
    return $?
  fi

  fail "neither runuser nor su is available to drop privileges to ${SERVICE_USER}"
}
