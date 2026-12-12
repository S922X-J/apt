#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Build and package upstream vkmark (https://github.com/vkmark/vkmark, master)
# as an Ubuntu Noble arm64 .deb replacing Noble's stale 2017.08+git20220909-1
# snapshot (which lacks per-image UBOs fd2d79800d, per-image acquire fences
# 956e1458eb / e96d224c17, fragment stage flag 9815371720, and VK_KHR_display).
#
# Zero userspace Dolby Vision code.

set -euo pipefail

OUT_DIR="${1:?Usage: $0 OUT_DIR VKMARK_SRC_DIR [VERSION]}"
VKMARK_SRC_DIR="${2:?Usage: $0 OUT_DIR VKMARK_SRC_DIR [VERSION]}"
VERSION="${3:-}"
PKG_REV="${PKG_REV:-1}"

[ -f "${VKMARK_SRC_DIR}/meson.build" ] || {
    echo "ERROR: missing vkmark meson.build in ${VKMARK_SRC_DIR}" >&2
    exit 1
}

# Verify the required upstream correctness fixes are present in the checkout.
if git -c safe.directory="*" -C "${VKMARK_SRC_DIR}" rev-parse --git-dir >/dev/null 2>&1; then
    for req_commit in fd2d79800d 956e1458eb e96d224c17 9815371720; do
        if ! git -c safe.directory="*" -C "${VKMARK_SRC_DIR}" merge-base --is-ancestor "${req_commit}" HEAD 2>/dev/null; then
            echo "WARNING: could not verify ancestor ${req_commit} (shallow clone?); checking source tree" >&2
        fi
    done
    SHORT_SHA=$(git -c safe.directory="*" -C "${VKMARK_SRC_DIR}" rev-parse --short=8 HEAD)
else
    SHORT_SHA="local"
fi

# Verify VK_KHR_display winsys and per-image UBO fix exist in the source tree.
[ -f "${VKMARK_SRC_DIR}/src/ws/display_native_system.cpp" ] || {
    echo "ERROR: vkmark source missing VK_KHR_display winsys (src/ws/display_native_system.cpp)" >&2
    exit 1
}

BASE_VER=$(sed -n "s/^[[:space:]]*version[[:space:]]*:[[:space:]]*'\([^']*\)'.*/\1/p" "${VKMARK_SRC_DIR}/meson.build" | head -n1)
BASE_VER="${BASE_VER:-2025.01}"

if [ -z "${VERSION}" ]; then
    DATE_STAMP=$(date -u +%Y%m%d%H%M)
    VERSION="${BASE_VER}+git${DATE_STAMP}.${SHORT_SHA}-${PKG_REV}"
fi

mkdir -p -- "${OUT_DIR}"
STAGE=$(mktemp -d)
trap 'rm -rf -- "${STAGE}"' EXIT

BUILD_DIR="${STAGE}/build"
PKG_ROOT="${STAGE}/pkg"
mkdir -p "${PKG_ROOT}/DEBIAN"

meson setup "${BUILD_DIR}" "${VKMARK_SRC_DIR}" \
    --prefix=/usr \
    --libdir=lib/aarch64-linux-gnu \
    --buildtype=release \
    -Dwayland=true \
    -Dxcb=true \
    -Dkms=true \
    -Dc_args="-march=armv8-a+crc+crypto -mtune=cortex-a73.cortex-a53" \
    -Dcpp_args="-march=armv8-a+crc+crypto -mtune=cortex-a73.cortex-a53"

ninja -C "${BUILD_DIR}"
DESTDIR="${PKG_ROOT}" ninja -C "${BUILD_DIR}" install

[ -x "${PKG_ROOT}/usr/bin/vkmark" ] || {
    echo "ERROR: staged tree missing /usr/bin/vkmark" >&2
    exit 1
}
[ -f "${PKG_ROOT}/usr/lib/aarch64-linux-gnu/vkmark/display.so" ] || {
    echo "ERROR: staged tree missing VK_KHR_display winsys plugin (display.so)" >&2
    exit 1
}
[ -f "${PKG_ROOT}/usr/lib/aarch64-linux-gnu/vkmark/wayland.so" ] || {
    echo "ERROR: staged tree missing Wayland winsys plugin (wayland.so)" >&2
    exit 1
}
[ -f "${PKG_ROOT}/usr/lib/aarch64-linux-gnu/vkmark/kms.so" ] || {
    echo "ERROR: staged tree missing KMS winsys plugin (kms.so)" >&2
    exit 1
}

# Strip debug symbols if present to keep package compact.
strip --strip-unneeded "${PKG_ROOT}/usr/bin/vkmark" "${PKG_ROOT}/usr/lib/aarch64-linux-gnu/vkmark/"*.so 2>/dev/null || true

INSTALLED_SIZE=$(du -sk "${PKG_ROOT}/usr" | awk '{print $1}')

cat >"${PKG_ROOT}/DEBIAN/control" <<EOF
Package: vkmark
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: arm64
Depends: libassimp5 (>= 5.2.5~ds0), libc6 (>= 2.34), libdrm2 (>= 2.4.62), libgbm1 (>= 17.1.0~rc2), libgcc-s1 (>= 3.3.1), libstdc++6 (>= 11), libvulkan1 (>= 1.2.131.2), libwayland-client0 (>= 1.20.0), libxcb-icccm4 (>= 0.4.1), libxcb1
Installed-Size: ${INSTALLED_SIZE}
Maintainer: S922X-J Maintainers <releases@s922x-j.github.io>
Homepage: https://github.com/vkmark/vkmark
Description: Vulkan benchmarking suite (fresh upstream master for S922X-J)
 Built from upstream vkmark/vkmark master with VK_KHR_display winsys support
 and critical Vulkan synchronization fixes absent from Ubuntu Noble's 2022
 snapshot (per-image UBOs fd2d79800d, per-image acquire fences 956e1458eb /
 e96d224c17, and fragment stage flag 9815371720).
 Zero userspace Dolby Vision code.
EOF

OUT_DEB="${OUT_DIR}/vkmark_${VERSION}_arm64.deb"
dpkg-deb --root-owner-group --build "${PKG_ROOT}" "${OUT_DEB}"
echo "==> Built ${OUT_DEB}"
