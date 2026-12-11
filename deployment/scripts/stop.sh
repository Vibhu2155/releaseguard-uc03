#!/usr/bin/env bash
#
# CodeDeploy hook: ApplicationStop
#
# Runs BEFORE the new revision is downloaded, and it is executed from the
# PREVIOUS successful revision's bundle (the agent keeps the old revision's
# deployment-archive on disk for exactly this purpose). It is skipped entirely
# on the first deployment to a fresh instance, so it must be safe when nothing
# is installed yet.
#
# Consequences that shape this script:
#   * common.sh is sourced from THIS script's directory, i.e. the old bundle -
#     never from /opt/releaseguard/deployment, which may not exist yet.
#   * It must not reference any file that only the NEW revision ships.
#   * It must not depend on CodeDeploy's current working directory.
#
# Responsibility: stop releaseguard.service gracefully and nothing else.
# CodeDeploy sends SIGTERM; the app drains for up to 10s, and systemd's
# TimeoutStopSec=30 leaves headroom before SIGKILL.

set -Eeuo pipefail

HOOK_NAME="ApplicationStop"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
source "${SCRIPT_DIR}/common.sh"

info "stopping ${SERVICE_NAME} for the incoming revision"

if ! command -v systemctl >/dev/null 2>&1; then
  warn "systemctl is unavailable on this host; nothing to stop"
  exit 0
fi

if ! service_unit_installed; then
  info "${UNIT_FILE} does not exist yet (first deployment); nothing to stop"
  exit 0
fi

if ! is_service_active; then
  info "${SERVICE_NAME} is already inactive; nothing to stop"
  exit 0
fi

# Only this unit is stopped. No pkill, no docker, no other applications.
systemctl stop "$SERVICE_NAME" || fail "systemctl stop ${SERVICE_NAME} failed"

# Bounded wait: the application caps its own drain at 10s, so 30 attempts of 1s
# is a generous ceiling that still fails fast if something is wedged.
for _ in $(seq 1 30); do
  if ! is_service_active; then
    info "${SERVICE_NAME} stopped cleanly"
    exit 0
  fi
  sleep 1
done

fail "${SERVICE_NAME} did not stop within 30s"
