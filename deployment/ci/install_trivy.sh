#!/usr/bin/env bash
#
# Installs a PINNED Trivy binary for the security scan in buildspec.yml.
#
# Pinning matters here: `curl | sh` from a moving branch would make the scan
# non-reproducible and would let an upstream change alter the build result
# without a commit in this repository. The version AND the tarball checksum are
# both pinned, so a swapped or corrupted release asset fails the build instead
# of being scanned with.
#
# Usage:
#   install_trivy.sh [install-dir]        # default: /usr/local/bin
#
# Requires: curl, tar, sha256sum (coreutils) or shasum (macOS), x86_64 Linux.
# CodeBuild standard images satisfy all of these and run the build as root.

set -Eeuo pipefail

TRIVY_VERSION="0.77.0"
TRIVY_TARBALL_SHA256="c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6"

INSTALL_DIR="${1:-${TRIVY_INSTALL_DIR:-/usr/local/bin}}"

log() { printf '[install-trivy] %s\n' "$*"; }
die() {
  printf '[install-trivy] ERROR %s\n' "$*" >&2
  exit 1
}

case "$(uname -m)" in
  x86_64 | amd64) TRIVY_ARCH="64bit" ;;
  aarch64 | arm64) TRIVY_ARCH="ARM64" ;;
  *) die "unsupported architecture: $(uname -m)" ;;
esac

command -v curl >/dev/null 2>&1 || die "curl is required"
command -v tar >/dev/null 2>&1 || die "tar is required"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/install-trivy.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

TARBALL="${WORK_DIR}/trivy.tar.gz"
DOWNLOAD_URL="https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-${TRIVY_ARCH}.tar.gz"

log "downloading trivy v${TRIVY_VERSION} (${TRIVY_ARCH})"
curl -fsSL --retry 3 --retry-delay 2 --max-time 300 -o "$TARBALL" "$DOWNLOAD_URL" \
  || die "download failed: ${DOWNLOAD_URL}"

if command -v sha256sum >/dev/null 2>&1; then
  actual_sha256="$(sha256sum "$TARBALL" | awk '{print $1}')"
elif command -v shasum >/dev/null 2>&1; then
  actual_sha256="$(shasum -a 256 "$TARBALL" | awk '{print $1}')"
else
  die "neither sha256sum nor shasum is available for checksum verification"
fi

if [ "$actual_sha256" != "$TRIVY_TARBALL_SHA256" ]; then
  die "checksum mismatch for trivy v${TRIVY_VERSION}: expected ${TRIVY_TARBALL_SHA256}, got ${actual_sha256}"
fi
log "checksum verified"

tar -xzf "$TARBALL" -C "$WORK_DIR" trivy || die "could not extract the trivy binary"

if [ ! -w "$INSTALL_DIR" ]; then
  die "install directory ${INSTALL_DIR} is not writable; pass a writable directory as the first argument"
fi

install -m 0755 "${WORK_DIR}/trivy" "${INSTALL_DIR}/trivy" || die "could not install trivy into ${INSTALL_DIR}"

installed_version="$("${INSTALL_DIR}/trivy" --version 2>/dev/null | awk '/^Version:/ {print $2}')"
[ "$installed_version" = "$TRIVY_VERSION" ] \
  || die "installed trivy reports version '${installed_version}', expected '${TRIVY_VERSION}'"

log "trivy ${installed_version} installed at ${INSTALL_DIR}/trivy"
