#!/usr/bin/env bash
#
# CodeDeploy hook: AfterInstall
#
# Runs AFTER the Install event has copied the new revision into ${APP_DIR} and
# BEFORE the service is started. Installs production dependencies, applies the
# final ownership policy and installs the systemd unit.
#
# Executed from the extracted revision bundle, so every bundled file it needs is
# resolved relative to this script (SCRIPT_DIR) - never relative to the current
# working directory, which CodeDeploy does not guarantee.
#
# NETWORK REQUIREMENT: 'npm ci --omit=dev' resolves packages from the public
# npm registry, so the instance needs outbound HTTPS to registry.npmjs.org
# (NAT gateway or HTTP proxy; an AWS interface endpoint only exposes AWS
# services and cannot serve the public npm registry). An offline strategy
# (vendored tarballs, npm cache snapshot, or shipping node_modules in the
# artifact) is deliberately NOT implemented in V1.

set -Eeuo pipefail

HOOK_NAME="AfterInstall"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
source "${SCRIPT_DIR}/common.sh"

require_root
require_systemctl

# --- 1. The revision must actually be on disk --------------------------------

info "verifying the installed revision in ${APP_DIR}"
[ -f "${APP_DIR}/package.json" ] || fail "${APP_DIR}/package.json is missing; the revision was not copied correctly"
[ -f "${APP_DIR}/package-lock.json" ] || fail "${APP_DIR}/package-lock.json is missing; reproducible installs are not possible"
[ -f "${APP_DIR}/${APP_ENTRYPOINT}" ] || fail "${APP_DIR}/${APP_ENTRYPOINT} is missing; there is nothing to start"
[ -d "${APP_DIR}/public" ] || fail "${APP_DIR}/public is missing; the dashboard would not be served"

# Guard against the classic mapping mistake: appspec.yml maps the CONTENTS of
# application/ into /opt/uc03-app, so a nested application/ directory here
# means the mapping is wrong.
if [ -d "${APP_DIR}/application" ]; then
  fail "${APP_DIR}/application exists: appspec.yml mapped the source directory instead of its contents"
fi

# --- 2. Ownership: hand the tree to the service account for npm ci -----------

# npm ci deletes and recreates node_modules, so the unprivileged install user
# needs write access to the application root while it runs. Section 5 hands the
# tree back to root once the install is finished.
info "handing ${APP_DIR} to ${SERVICE_USER} for the dependency install"
chown -R "${SERVICE_USER}:${SERVICE_GROUP}" "$APP_DIR" || fail "could not chown ${APP_DIR}"
chmod -R u=rwX,g=rX,o= "$APP_DIR" || fail "could not chmod ${APP_DIR}"
chmod 0750 "$APP_DIR" || fail "could not set mode on ${APP_DIR}"

# --- 3. Production dependencies ---------------------------------------------

info "installing production dependencies as ${SERVICE_USER} (requires npm registry access)"
if ! run_as_service_user "cd '${APP_DIR}' && npm ci --omit=dev --no-audit --no-fund"; then
  fail "npm ci --omit=dev failed; check outbound access to registry.npmjs.org and the npm cache at ${NPM_CACHE_DIR}"
fi

[ -d "${APP_DIR}/node_modules/express" ] || fail "express is not present in node_modules after npm ci"
[ -d "${APP_DIR}/node_modules/helmet" ] || fail "helmet is not present in node_modules after npm ci"

# npm writes as the service user, so the tree is already owned correctly; the
# explicit pass keeps repeat deployments deterministic.
chown -R "${SERVICE_USER}:${SERVICE_GROUP}" "${APP_DIR}/node_modules" || fail "could not chown node_modules"

# --- 4. systemd unit --------------------------------------------------------

# Prefer the unit that travelled with THIS revision: during a rollback the copy
# installed under ${DEPLOY_DIR} still belongs to the newer revision until the
# Install event overwrites it, so the bundle is the authoritative source.
BUNDLED_UNIT="${SCRIPT_DIR}/../systemd/${SERVICE_NAME}"
if [ ! -f "$BUNDLED_UNIT" ]; then
  BUNDLED_UNIT="${DEPLOY_DIR}/systemd/${SERVICE_NAME}"
fi
[ -f "$BUNDLED_UNIT" ] || fail "${SERVICE_NAME} is missing from the revision bundle and from ${DEPLOY_DIR}/systemd"

info "installing ${UNIT_FILE}"
install -o root -g root -m 0644 "$BUNDLED_UNIT" "$UNIT_FILE" || fail "could not install ${UNIT_FILE}"

# Unit files are only re-read after daemon-reload.
systemctl daemon-reload || fail "systemctl daemon-reload failed"

# --- 5. Final ownership policy ----------------------------------------------

# The service only ever reads its own code and writes its log, so nothing under
# ${APP_DIR} stays writable by the account that runs the application. The group
# keeps read/traverse access, which is what the unit's User/Group use.
info "restoring root ownership of ${APP_DIR} (service keeps group read access)"
chown -R root:"${SERVICE_GROUP}" "$APP_DIR" || fail "could not chown ${APP_DIR} to root"
chmod -R u=rwX,g=rX,o= "$APP_DIR" || fail "could not restrict permissions on ${APP_DIR}"
chmod 0750 "$APP_DIR" || fail "could not set mode on ${APP_DIR}"

# --- 6. Logging target ------------------------------------------------------

ensure_dir "$LOG_DIR" "$SERVICE_USER" "$SERVICE_GROUP" 0750
if [ ! -f "$LOG_FILE" ]; then
  install -o "$SERVICE_USER" -g "$SERVICE_GROUP" -m 0640 /dev/null "$LOG_FILE" \
    || fail "could not create ${LOG_FILE}"
fi
chown "${SERVICE_USER}:${SERVICE_GROUP}" "$LOG_FILE" || fail "could not chown ${LOG_FILE}"

info "after-install preparation complete"
