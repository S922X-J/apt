#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Build s922x-j-tuning_<version>_all.deb containing:
#   - S922X-J Cortex-A73 IRQ affinity tuner (systemd unit + udev rules + script)
#   - Persistent Mesa shader cache config (environment.d + profile.d + tmpfiles.d)
#   - Wayland kiosk drop-in + reference mpv Wayland overlay profile
#
# Usage:
#   build-tuning-deb.sh OUT_DIR [SRC_DIR] [VERSION]

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd -P)
REPO_ROOT=$(cd -- "${SCRIPT_DIR}/.." && pwd -P)

OUT_DIR="${1:?Usage: $0 OUT_DIR [SRC_DIR] [VERSION]}"
SRC_DIR="${2:-${REPO_ROOT}/tuning}"
VERSION="${3:-}"

[ -d "${SRC_DIR}/etc" ] || { echo "ERROR: missing ${SRC_DIR}/etc" >&2; exit 1; }
[ -f "${SRC_DIR}/usr/local/sbin/s922x-irq-affinity.sh" ] || {
    echo "ERROR: missing ${SRC_DIR}/usr/local/sbin/s922x-irq-affinity.sh" >&2
    exit 1
}

bash -n "${SRC_DIR}/usr/local/sbin/s922x-irq-affinity.sh"

if [ -z "${VERSION}" ]; then
    SHORT_SHA=$(git -C "${REPO_ROOT}" rev-parse --short=8 HEAD 2>/dev/null || echo "local")
    DATE_STAMP=$(date -u +%Y%m%d%H%M)
    VERSION="1.0.0+s922xj.${DATE_STAMP}.git${SHORT_SHA}"
fi

mkdir -p -- "${OUT_DIR}"
WORK=$(mktemp -d)
trap 'rm -rf -- "${WORK}"' EXIT

PKG_ROOT="${WORK}/s922x-j-tuning"
mkdir -p "${PKG_ROOT}/DEBIAN"

cp -a "${SRC_DIR}/etc" "${PKG_ROOT}/"
cp -a "${SRC_DIR}/usr" "${PKG_ROOT}/"
chmod 0755 "${PKG_ROOT}/usr/local/sbin/s922x-irq-affinity.sh"
chmod 0644 \
    "${PKG_ROOT}/etc/systemd/system/s922x-irq-affinity.service" \
    "${PKG_ROOT}/etc/systemd/system/am6b-jellyfin-kiosk.service.d/10-wayland-perf.conf" \
    "${PKG_ROOT}/etc/udev/rules.d/99-s922x-irq-affinity.rules" \
    "${PKG_ROOT}/etc/environment.d/60-s922x-mesa-shader-cache.conf" \
    "${PKG_ROOT}/etc/profile.d/60-s922x-mesa-shader-cache.sh" \
    "${PKG_ROOT}/etc/tmpfiles.d/s922x-mesa-shader-cache.conf" \
    "${PKG_ROOT}/etc/mpv/mpv-wayland-overlay.conf"

cat > "${PKG_ROOT}/DEBIAN/conffiles" <<'EOF'
/etc/environment.d/60-s922x-mesa-shader-cache.conf
/etc/profile.d/60-s922x-mesa-shader-cache.sh
/etc/tmpfiles.d/s922x-mesa-shader-cache.conf
/etc/udev/rules.d/99-s922x-irq-affinity.rules
/etc/systemd/system/s922x-irq-affinity.service
/etc/systemd/system/am6b-jellyfin-kiosk.service.d/10-wayland-perf.conf
/etc/mpv/mpv-wayland-overlay.conf
EOF

cat > "${PKG_ROOT}/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v systemd-tmpfiles >/dev/null 2>&1; then
    systemd-tmpfiles --create /etc/tmpfiles.d/s922x-mesa-shader-cache.conf || true
fi
if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload || true
    systemctl enable --now s922x-irq-affinity.service || true
fi
if [ -d /run/udev ] && command -v udevadm >/dev/null 2>&1; then
    udevadm control --reload-rules || true
fi
EOF
chmod 0755 "${PKG_ROOT}/DEBIAN/postinst"

cat > "${PKG_ROOT}/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "remove" ] && [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    systemctl disable --now s922x-irq-affinity.service || true
fi
EOF
chmod 0755 "${PKG_ROOT}/DEBIAN/prerm"

INSTALLED_SIZE=$(du -sk "${PKG_ROOT}" | awk '{print $1}')
cat > "${PKG_ROOT}/DEBIAN/control" <<EOF
Package: s922x-j-tuning
Version: ${VERSION}
Section: admin
Priority: optional
Architecture: all
Multi-Arch: foreign
Installed-Size: ${INSTALLED_SIZE}
Maintainer: S922X-J Maintainers <releases@s922x-j.github.io>
Homepage: https://github.com/S922X-J/apt
Description: S922X-J Cortex-A73 IRQ affinity and persistent Mesa shader cache tuning
 Installs a systemd service and udev rules that pin GPU (panfrost), video
 decoder (meson-vdec), Ethernet (eth0/end0/stmmac), and USB3 (xhci) IRQs off
 CPU0 (Cortex-A53) onto big Cortex-A73 cores (CPU2-CPU5), together with
 persistent Mesa shader cache defaults and reference Wayland overlay mpv
 profiles. Zero userspace Dolby Vision code.
EOF

DEB_PATH="${OUT_DIR}/s922x-j-tuning_${VERSION}_all.deb"
dpkg-deb --root-owner-group --build "${PKG_ROOT}" "${DEB_PATH}"
echo "==> Built ${DEB_PATH}"
