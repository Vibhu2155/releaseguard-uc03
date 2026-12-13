#!/usr/bin/env bash
#
# CodeDeploy hook: AfterAllowTraffic
#
# EC2/On-Premises blue-green only. The agent registers the replacement instance
# with the target group (AllowTraffic) and then runs this hook, so by the time it
# executes the load balancer has already been given the new revision as a
# traffic target. ValidateService runs BEFORE that registration: a failure there
# is contained without any production request reaching the new revision, and
# CodeDeploy reports that no rollback was needed because traffic rerouting had
# not started.
#
# A failure here is therefore a POST-TRAFFIC failure, which is the only kind that
# makes CodeDeploy perform an automatic rollback to the previous revision.
#
# What this hook does NOT do: it does not stop the service, rewrite files, touch
# target-group registrations, manipulate alarms, sleep to widen the exposure
# window, or call an AWS API. It reads the installed release version and exits.
# The rollback itself belongs to CodeDeploy.
#
# Reference (EC2/On-Premises lifecycle hooks, not ECS/Lambda):
# https://docs.aws.amazon.com/codedeploy/latest/userguide/reference-appspec-file-structure-hooks.html

set -Eeuo pipefail

HOOK_NAME="AfterAllowTraffic"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
source "${SCRIPT_DIR}/common.sh"

# --- Installed release identity ---------------------------------------------
#
# The version is read from the INSTALLED release (APP_DIR), not from this
# bundle: after the traffic shift the instance is serving APP_DIR, and that is
# the revision a rollback would have to undo.
#
# A missing or unreadable package.json is NOT the deliberate demonstration, so it
# gets its own diagnostic. Reporting "V3 demonstration" for a broken install
# would make a real deployment defect look intentional.

[ -f "${APP_DIR}/package.json" ] \
  || fail "${APP_DIR}/package.json is missing; the installed release identity cannot be read"

RELEASE_VERSION="$(
  node -e 'process.stdout.write(String(require(process.argv[1]).version || ""))' "${APP_DIR}/package.json" 2>/dev/null
)" || fail "could not read the release version from ${APP_DIR}/package.json; the installed release identity is invalid"

[ -n "$RELEASE_VERSION" ] \
  || fail "${APP_DIR}/package.json has no version field; the installed release identity is invalid"

info "revision ${RELEASE_VERSION} is registered with the load balancer and receiving traffic"

# --- Controlled post-traffic rollback demonstration --------------------------
#
# Keyed on the release version, so it fires on EVERY 3.0.0 replacement instance
# that reaches this hook - not only on the last one - and never on 2.0.0 or any
# other release. Because each instance runs its own copy of this hook, the first
# V3 instance to reach it is enough to fail the deployment; the hook does not
# wait for the fleet, and it does not depend on hook ordering between instances.

if [ "$RELEASE_VERSION" = "3.0.0" ]; then
  fail "V3 demonstration: deliberate AfterAllowTraffic failure for revision ${RELEASE_VERSION}"
fi

info "post-traffic validation passed for ${APP_DISPLAY_NAME} ${RELEASE_VERSION}"
exit 0
