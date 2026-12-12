#!/usr/bin/env bash
#
# CodeDeploy hook: BeforeInstall
#
# Runs BEFORE the new revision's files are copied, so it prepares the host:
# runtime prerequisites, the unprivileged service account, and the directories
# with the ownership the later hooks and systemd depend on.
#
# This hook is executed from the extracted revision bundle, but on a FIRST
# deployment nothing under ${APP_DIR} or ${DEPLOY_DIR} exists yet: every path
# below is created here, never assumed. Idempotent by design, so a repeat
# deployment, a rollback and a first deployment on a fresh ASG instance all take
# the same path. Nothing here deletes application data, logs, or agent files.

set -Eeuo pipefail

HOOK_NAME="BeforeInstall"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
source "${SCRIPT_DIR}/common.sh"

require_root
require_systemctl

info "validating runtime prerequisites"
require_node_22
require_npm
require_curl

# The service account must exist BEFORE any directory is assigned to it.
# ensure_dir runs `install -d -o releaseguard -g releaseguard`, and install(1)
# rejects an owner or group that does not exist, so on a fresh instance this
# ordering is not cosmetic: creating the account first is what makes the calls
# below succeed. Account first, always.
ensure_group
ensure_user

# npm needs a writable HOME for its cache when it runs as the service user.
# STATE_DIR is also the account's home directory (useradd --home-dir).
ensure_dir "$STATE_DIR" "$SERVICE_USER" "$SERVICE_GROUP" 0750
ensure_dir "$NPM_CACHE_DIR" "$SERVICE_USER" "$SERVICE_GROUP" 0750

# Application root: root-owned parent, application-owned content. install.sh
# re-applies ownership after CodeDeploy copies the revision in.
ensure_dir "$APP_DIR" "$SERVICE_USER" "$SERVICE_GROUP" 0755

# Deployment bundle (scripts, systemd unit, manifest) installed by CodeDeploy.
ensure_dir "$DEPLOY_ROOT" root root 0755
ensure_dir "$DEPLOY_DIR" root root 0755

# Log directory: writable by the service account, not world-readable.
ensure_dir "$LOG_DIR" "$SERVICE_USER" "$SERVICE_GROUP" 0750

# systemd's append: target must exist; create it once, never truncate it.
if [ ! -f "$LOG_FILE" ]; then
  install -o "$SERVICE_USER" -g "$SERVICE_GROUP" -m 0640 /dev/null "$LOG_FILE" \
    || fail "could not create ${LOG_FILE}"
  info "created ${LOG_FILE}"
fi

# The installed copy under ${DEPLOY_DIR} only exists from the Install event
# onwards (this hook runs before it), so the chmod is guarded. Hooks themselves
# are executed from the revision bundle, whose mode bits come from the archive:
# package_artifact.sh chmods every *.sh to 0755 before zipping and
# verify_artifact.sh fails the build when a hook is not executable in the zip.
# This block only keeps the installed copy usable for a manual re-run.
if [ -d "${DEPLOY_DIR}/scripts" ]; then
  chmod 0755 "${DEPLOY_DIR}/scripts" || fail "could not set mode on ${DEPLOY_DIR}/scripts"
  find "${DEPLOY_DIR}/scripts" -maxdepth 1 -type f -name '*.sh' -exec chmod 0755 {} + \
    || fail "could not make the installed hook copies executable"
fi

info "before-install preparation complete"
