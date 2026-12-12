#!/usr/bin/env bash
#
# CodeDeploy hook: ApplicationStart
#
# Enables and (re)starts releaseguard.service through systemd. The application
# is never launched as a detached background process: systemd owns the process
# so restarts, logs and the blue-green handover stay observable.

set -Eeuo pipefail

HOOK_NAME="ApplicationStart"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
source "${SCRIPT_DIR}/common.sh"

require_root
require_systemctl

service_unit_installed || fail "${UNIT_FILE} is not installed; AfterInstall did not complete"

# Idempotent, and it keeps the service coming back after an ASG instance reboot.
info "enabling ${SERVICE_NAME}"
systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || fail "systemctl enable ${SERVICE_NAME} failed"

# 'restart' also starts a unit that is not running yet, so this works on a
# fresh instance and on a replacement deployment without branching.
info "restarting ${SERVICE_NAME}"
if ! systemctl restart "$SERVICE_NAME"; then
  systemctl status "$SERVICE_NAME" --no-pager --lines=20 >&2 || true
  fail "systemctl restart ${SERVICE_NAME} failed"
fi

# systemd reports 'active' as soon as the process is spawned; ValidateService
# is what proves the HTTP layer actually works.
for _ in $(seq 1 15); do
  if is_service_active; then
    info "${SERVICE_NAME} is active"
    exit 0
  fi
  sleep 1
done

error "diagnostics follow"
systemctl status "$SERVICE_NAME" --no-pager --lines=30 >&2 || true
journalctl -u "$SERVICE_NAME" --no-pager --lines=50 >&2 || true

fail "${SERVICE_NAME} did not become active within 15s"
