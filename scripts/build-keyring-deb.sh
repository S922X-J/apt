#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Build s922x-j-archive-keyring_<version>_all.deb containing:
#   - /usr/share/keyrings/s922x-j-archive-keyring.gpg (public key only)
#   - /etc/apt/sources.list.d/s922x-j.sources (DEB822)
#   - /etc/apt/preferences.d/s922x-j.pref (Origin: S922X-J, Pin-Priority: 650)
#   - /etc/apt/preferences.d/s922x-j-ffmpeg.pref (FFmpeg/libav*, Pin-Priority: 1001)

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd -P)
REPO_ROOT=$(cd -- "${SCRIPT_DIR}/.." && pwd -P)

OUT_DIR="${1:?Usage: $0 OUT_DIR [FFMPEG_PREF] [VERSION]}"
FFMPEG_PREF="${2:-${REPO_ROOT}/../linux-ugoos-am6b/patches/ffmpeg/s922x-j-ffmpeg.pref}"
VERSION="${3:-$(date -u +%Y.%m.%d.%H%M)}"
KEYRING_SRC="${REPO_ROOT}/keys/s922x-j-archive-keyring.gpg"

[ -f "${KEYRING_SRC}" ] || { echo "ERROR: missing public keyring ${KEYRING_SRC}" >&2; exit 1; }
[ -f "${FFMPEG_PREF}" ] || { echo "ERROR: missing FFmpeg APT pin file ${FFMPEG_PREF}" >&2; exit 1; }
mkdir -p -- "${OUT_DIR}"

STAGE=$(mktemp -d)
trap 'rm -rf -- "${STAGE}"' EXIT

PKG_ROOT="${STAGE}/pkg"
mkdir -p \
    "${PKG_ROOT}/DEBIAN" \
    "${PKG_ROOT}/usr/share/keyrings" \
    "${PKG_ROOT}/etc/apt/sources.list.d" \
    "${PKG_ROOT}/etc/apt/preferences.d"

install -m 0644 "${KEYRING_SRC}" "${PKG_ROOT}/usr/share/keyrings/s922x-j-archive-keyring.gpg"

cat >"${PKG_ROOT}/etc/apt/sources.list.d/s922x-j.sources" <<'EOF'
Types: deb
URIs: https://s922x-j.github.io/apt
Suites: noble
Components: main
Architectures: arm64
Signed-By: /usr/share/keyrings/s922x-j-archive-keyring.gpg
EOF
chmod 0644 "${PKG_ROOT}/etc/apt/sources.list.d/s922x-j.sources"

cat >"${PKG_ROOT}/etc/apt/preferences.d/s922x-j.pref" <<'EOF'
Package: *
Pin: release o=S922X-J
Pin-Priority: 650
EOF
chmod 0644 "${PKG_ROOT}/etc/apt/preferences.d/s922x-j.pref"

install -m 0644 "${FFMPEG_PREF}" "${PKG_ROOT}/etc/apt/preferences.d/s922x-j-ffmpeg.pref"

cat >"${PKG_ROOT}/DEBIAN/conffiles" <<'EOF'
/etc/apt/sources.list.d/s922x-j.sources
/etc/apt/preferences.d/s922x-j.pref
/etc/apt/preferences.d/s922x-j-ffmpeg.pref
EOF

INSTALLED_SIZE=$(du -sk "${PKG_ROOT}/usr" "${PKG_ROOT}/etc" | awk '{s+=$1} END {print s}')

cat >"${PKG_ROOT}/DEBIAN/control" <<EOF
Package: s922x-j-archive-keyring
Version: ${VERSION}
Section: misc
Priority: optional
Architecture: all
Multi-Arch: foreign
Installed-Size: ${INSTALLED_SIZE}
Maintainer: S922X-J Maintainers <releases@s922x-j.github.io>
Homepage: https://s922x-j.github.io/apt/
Description: S922X-J APT archive signing key, DEB822 source, and pins
 Installs the S922X-J Archive Signing Key (Ed25519), the DEB822 APT source
 configuration for https://s922x-j.github.io/apt (Ubuntu Noble arm64), and
 APT pin preferences (Origin "S922X-J", priority 650 default + priority 1001
 for S922X-J FFmpeg/libav runtime packages to prevent upstream security
 upgrades from clobbering V4L2-M2M DRM_PRIME / AM21C10 support).
EOF

OUT_DEB="${OUT_DIR}/s922x-j-archive-keyring_${VERSION}_all.deb"
dpkg-deb --root-owner-group --build "${PKG_ROOT}" "${OUT_DEB}"
echo "==> Built ${OUT_DEB}"
