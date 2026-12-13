#!/usr/bin/env bash
#
# Builds the CodeDeploy deployment artifact locally, with the same allowlist
# that buildspec.yml uses in AWS CodeBuild.
#
# Why an allowlist: copying the repository would drag in node_modules, .git,
# terraform state, tests and local logs. Only these paths are ever shipped:
#
#   appspec.yml
#   application/package.json
#   application/package-lock.json
#   application/src/
#   application/public/
#   deployment/scripts/    (common.sh + the 6 lifecycle hooks only)
#   deployment/systemd/
#   release-manifest.json
#
# CI-only tooling (package_artifact.sh, verify_artifact.sh, ci/) and the
# deployment README stay in the repository and never enter the archive.
#
# Usage:
#   package_artifact.sh          # stage + verify
#   package_artifact.sh --zip    # stage + verify + BuildArtifact.zip
#
# Output (git-ignored): deployment/build/
# Nothing here needs root, AWS credentials or network access.

set -Eeuo pipefail

HOOK_NAME="package_artifact"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
# shellcheck source=./common.sh
source "${SCRIPT_DIR}/common.sh"

BUILD_DIR="${REPO_ROOT}/deployment/build"
STAGING_DIR="${BUILD_DIR}/staging"
ZIP_FILE="${BUILD_DIR}/BuildArtifact.zip"

MAKE_ZIP=0

for argument in "$@"; do
  case "$argument" in
    --zip) MAKE_ZIP=1 ;;
    -h | --help)
      sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      printf 'unknown argument: %s\n' "$argument" >&2
      exit 2
      ;;
  esac
done

# --- Safety: only ever delete our own build directory ------------------------

case "$BUILD_DIR" in
  "${REPO_ROOT}/deployment/build") ;;
  *) fail "refusing to operate on an unexpected build directory: ${BUILD_DIR}" ;;
esac

if [ -z "$REPO_ROOT" ] || [ "$REPO_ROOT" = "/" ]; then
  fail "could not resolve the repository root"
fi

# --- Inputs ------------------------------------------------------------------

for required in \
  "${REPO_ROOT}/appspec.yml" \
  "${REPO_ROOT}/application/package.json" \
  "${REPO_ROOT}/application/package-lock.json" \
  "${REPO_ROOT}/application/src/server.js" \
  "${REPO_ROOT}/application/public/index.html" \
  "${REPO_ROOT}/deployment/systemd/${SERVICE_NAME}"; do
  [ -f "$required" ] || fail "required input is missing: ${required#"${REPO_ROOT}/"}"
done

# --- Clean staging -----------------------------------------------------------

info "cleaning ${STAGING_DIR#"${REPO_ROOT}/"}"
rm -rf "$STAGING_DIR"
mkdir -p "${STAGING_DIR}/application" "${STAGING_DIR}/deployment"

# --- Allowlisted copy --------------------------------------------------------

info "staging the allowlisted artifact contents"

cp "${REPO_ROOT}/appspec.yml" "${STAGING_DIR}/appspec.yml"

cp "${REPO_ROOT}/application/package.json" "${STAGING_DIR}/application/package.json"
cp "${REPO_ROOT}/application/package-lock.json" "${STAGING_DIR}/application/package-lock.json"
cp -R "${REPO_ROOT}/application/src" "${STAGING_DIR}/application/src"
cp -R "${REPO_ROOT}/application/public" "${STAGING_DIR}/application/public"

# deployment/ is staged file by file, not with `cp -R deployment`. The instance
# only needs what the lifecycle hooks execute at runtime:
#   common.sh     - sourced by every hook
#   the 6 hooks   - named by appspec.yml
#   systemd/      - the unit AfterInstall installs
# CI-only tooling (package_artifact.sh, verify_artifact.sh, ci/) and docs are
# deliberately NOT shipped: they never run on the instance, and every extra file
# in the archive is another thing a reviewer has to trust.
mkdir -p "${STAGING_DIR}/deployment/scripts" "${STAGING_DIR}/deployment/systemd"

RUNTIME_SCRIPTS="
common.sh
stop.sh
before_install.sh
install.sh
start.sh
validate.sh
after_allow_traffic.sh"

for script_name in $RUNTIME_SCRIPTS; do
  cp "${REPO_ROOT}/deployment/scripts/${script_name}" \
    "${STAGING_DIR}/deployment/scripts/${script_name}"
done

cp "${REPO_ROOT}/deployment/systemd/${SERVICE_NAME}" \
  "${STAGING_DIR}/deployment/systemd/${SERVICE_NAME}"

# Tests, README, node_modules and the CI scripts are intentionally absent: they
# are not needed at runtime, and CodeDeploy only receives what it must install.

# Hook scripts must be executable IN THE ARCHIVE. The CodeDeploy agent executes
# a hook from the extracted bundle, so the appspec `permissions` block (which
# only touches the installed copy, and only from the Install event onwards) can
# never substitute for this. chmod is a no-op on some Windows/DrvFs checkouts,
# so the mode is asserted afterwards instead of assumed.
for script_name in $RUNTIME_SCRIPTS; do
  chmod 0755 "${STAGING_DIR}/deployment/scripts/${script_name}" 2>/dev/null || true
  [ -x "${STAGING_DIR}/deployment/scripts/${script_name}" ] \
    || fail "staged ${script_name} is not executable; the CodeDeploy agent could not run it"
done

# Deterministic modes for everything else. On a DrvFs/Windows checkout chmod is a
# no-op and every file reports 0777, so this only takes effect where the real
# artifact is built (Linux, i.e. CodeBuild). Without it the archive would inherit
# whatever the checkout happened to use.
find "$STAGING_DIR" -type f ! -name '*.sh' -exec chmod 0644 {} + 2>/dev/null || true


# --- Release manifest --------------------------------------------------------

info "generating release-manifest.json"

# CodeBuild checks out the source without a .git directory when the source
# action does not fetch git metadata, so every git call here must be optional:
# CODEBUILD_RESOLVED_SOURCE_VERSION is the authoritative commit in the pipeline,
# and the working-tree values are only a local-development fallback.
GIT_COMMIT=""
GIT_BRANCH=""
GIT_SUBJECT=""
GIT_DIRTY="false"

if git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  GIT_COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || true)"
  GIT_BRANCH="$(git -C "$REPO_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  GIT_SUBJECT="$(git -C "$REPO_ROOT" log -1 --pretty=%s 2>/dev/null || true)"

  if [ -n "$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null || true)" ]; then
    GIT_DIRTY="true"
  fi
fi

# The JavaScript below is passed in single quotes on purpose: it must reach
# node unexpanded. The env assignments carry the git metadata into it.
# shellcheck disable=SC2016
APP_NAME_ENV="$APP_DISPLAY_NAME" \
GIT_COMMIT_ENV="$GIT_COMMIT" \
GIT_BRANCH_ENV="$GIT_BRANCH" \
GIT_SUBJECT_ENV="$GIT_SUBJECT" \
GIT_DIRTY_ENV="$GIT_DIRTY" \
node -e '
  const fs = require("node:fs");

  const [pkgPath, outPath] = process.argv.slice(1);
  const pkg = JSON.parse(fs.readFileSync(pkgPath, "utf8"));

  const env = process.env;
  const isCodeBuild = Boolean(env.CODEBUILD_BUILD_ID);

  // CodeBuild exposes the resolved commit for the pipeline source; locally we
  // fall back to the working tree. commitSource records which one was used so a
  // release can be traced even when no .git directory was checked out.
  const commit = env.CODEBUILD_RESOLVED_SOURCE_VERSION || env.GIT_COMMIT_ENV || "unknown";
  const commitSource = env.CODEBUILD_RESOLVED_SOURCE_VERSION
    ? "codebuild"
    : env.GIT_COMMIT_ENV
      ? "git-worktree"
      : "unavailable";
  const branch = env.CODEBUILD_WEBHOOK_HEAD_REF || env.GIT_BRANCH_ENV || "unknown";
  const subject = env.GIT_SUBJECT_ENV || "";

  const manifest = {
    application: env.APP_NAME_ENV || "CampusEvents",
    version: pkg.version,
    releaseId: `${env.APP_NAME_ENV || "CampusEvents"}-${pkg.version}-${commit.slice(0, 7)}`,
    generatedAt: new Date().toISOString(),
    generator: "deployment/scripts/package_artifact.sh",
    source: {
      repository: "https://github.com/Vibhu2155/releaseguard-uc03",
      branch,
      commit,
      commitShort: commit.slice(0, 7),
      commitSource,
      commitSubject: subject,
      worktreeDirty: env.GIT_DIRTY_ENV === "true"
    },
    build: {
      id: env.CODEBUILD_BUILD_ID || "local",
      producer: isCodeBuild ? "aws-codebuild" : "local"
    },
    runtime: {
      node: "22.x",
      entrypoint: "src/server.js",
      port: 8080,
      service: "releaseguard.service",
      installRoot: "/opt/uc03-app"
    }
  };

  fs.writeFileSync(outPath, `${JSON.stringify(manifest, null, 2)}\n`, "utf8");
' "${REPO_ROOT}/application/package.json" "${STAGING_DIR}/release-manifest.json" \
  || fail "could not generate release-manifest.json"

# --- Verify ------------------------------------------------------------------

info "verifying the staged artifact"
bash "${SCRIPT_DIR}/verify_artifact.sh" --staging "$STAGING_DIR" \
  || fail "artifact verification failed"

# --- Optional zip (local inspection only; never part of the artifact) --------

if [ "$MAKE_ZIP" -eq 1 ]; then
  command -v python3 >/dev/null 2>&1 || fail "python3 is required to create the local verification zip"

  info "creating ${ZIP_FILE#"${REPO_ROOT}/"}"
  rm -f "$ZIP_FILE"

  # ZipInfo.from_file keeps the Unix mode bits, so the exec bits survive.
  python3 - "$STAGING_DIR" "$ZIP_FILE" <<'PY' || fail "could not create the zip"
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

  bash "${SCRIPT_DIR}/verify_artifact.sh" --staging "$STAGING_DIR" --zip "$ZIP_FILE" \
    || fail "zip verification failed"

  info "zip size: $(du -k "$ZIP_FILE" | awk '{print $1}') KiB"
fi

info "staged artifact ready at ${STAGING_DIR#"${REPO_ROOT}/"}"
find "$STAGING_DIR" -type f | sed "s|^${STAGING_DIR}/|  |" | sort
