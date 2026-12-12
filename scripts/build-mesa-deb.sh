#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Repackage S922X-J/mesa's CI-verified mesa-panvk-bifrost-v7-arm64.tar.xz
# into an Ubuntu Noble arm64 .deb (s922x-j-mesa-panvk) that installs under
# /usr/local with ld.so.conf.d registration (Vulkan loader already scans
# /usr/local/share/vulkan/icd.d/ via default XDG_DATA_DIRS).
#
# Zero file conflicts with Ubuntu's Mesa packages: apt upgrade will never
# silently clobber panvk, and uninstalling restores stock Ubuntu Mesa cleanly.

set -euo pipefail

OUT_DIR="${1:?Usage: $0 OUT_DIR MESA_TARBALL [VERSION]}"
MESA_TARBALL="${2:?Usage: $0 OUT_DIR MESA_TARBALL [VERSION]}"
VERSION="${3:-}"
PKG_REV="${PKG_REV:-3}"

[ -f "${MESA_TARBALL}" ] || { echo "ERROR: missing Mesa tarball ${MESA_TARBALL}" >&2; exit 1; }

if [ -z "${VERSION}" ]; then
    TAR_SHORT=$(sha256sum "${MESA_TARBALL}" | awk '{print substr($1,1,8)}')
    DATE_STAMP=$(date -u +%Y%m%d%H%M)
    VERSION="27.0.0~git${DATE_STAMP}.${TAR_SHORT}-${PKG_REV}"
fi

mkdir -p -- "${OUT_DIR}"
STAGE=$(mktemp -d)
trap 'rm -rf -- "${STAGE}"' EXIT

EXTRACT_DIR="${STAGE}/extract"
PKG_ROOT="${STAGE}/pkg"
mkdir -p \
    "${EXTRACT_DIR}" \
    "${PKG_ROOT}/DEBIAN" \
    "${PKG_ROOT}/etc/glvnd/egl_vendor.d" \
    "${PKG_ROOT}/etc/ld.so.conf.d" \
    "${PKG_ROOT}/usr/local/lib" \
    "${PKG_ROOT}/usr/local/share"

tar -C "${EXTRACT_DIR}" -xJf "${MESA_TARBALL}"

[ -d "${EXTRACT_DIR}/usr/local/lib/aarch64-linux-gnu" ] || {
    echo "ERROR: tarball missing usr/local/lib/aarch64-linux-gnu" >&2
    exit 1
}
[ -f "${EXTRACT_DIR}/usr/local/share/vulkan/icd.d/panfrost_icd.aarch64.json" ] || {
    echo "ERROR: tarball missing usr/local/share/vulkan/icd.d/panfrost_icd.aarch64.json" >&2
    exit 1
}
[ -f "${EXTRACT_DIR}/usr/local/share/glvnd/egl_vendor.d/50_mesa.json" ] || {
    echo "ERROR: tarball missing usr/local/share/glvnd/egl_vendor.d/50_mesa.json (build Mesa with -Dglvnd=enabled)" >&2
    exit 1
}

cp -a "${EXTRACT_DIR}/usr/local/lib/aarch64-linux-gnu" "${PKG_ROOT}/usr/local/lib/"
rm -rf "${PKG_ROOT}/usr/local/lib/aarch64-linux-gnu/pkgconfig"

# Guard against non-GLVND ABI conflicts that would shadow system libglvnd0
# dispatch libraries (breaking Qt6, Kodi, RetroArch, Dolphin, SDL2/3).
for forbidden in libEGL.so libGLESv1_CM.so libGLESv2.so libGL.so libGLdispatch.so; do
    if compgen -G "${PKG_ROOT}/usr/local/lib/aarch64-linux-gnu/${forbidden}*" >/dev/null; then
        echo "ERROR: non-GLVND ${forbidden}* found in Mesa tarball (must build with -Dglvnd=enabled)" >&2
        exit 1
    fi
done

# Guard against runtime LLVM bloat (panfrost/panvk only need build-time mesa_clc).
if command -v readelf >/dev/null 2>&1; then
    while IFS= read -r sofile; do
        if readelf -d "${sofile}" 2>/dev/null | grep -qE 'NEEDED.*lib(LLVM|clang)'; then
            echo "ERROR: ${sofile} links against LLVM/Clang at runtime (build Mesa with -Dmesa-clc=system -Dllvm=disabled)" >&2
            exit 1
        fi
    done < <(find "${PKG_ROOT}/usr/local/lib/aarch64-linux-gnu" -type f -name '*.so*')
fi

cp -a "${EXTRACT_DIR}/usr/local/share/vulkan" "${PKG_ROOT}/usr/local/share/"
cp -a "${EXTRACT_DIR}/usr/local/share/glvnd" "${PKG_ROOT}/usr/local/share/"
# Ubuntu Noble's libglvnd libEGL.so.1 scans /etc/glvnd/egl_vendor.d and
# /usr/share/glvnd/egl_vendor.d (not /usr/local/share/glvnd/egl_vendor.d).
# Installing /etc/glvnd/egl_vendor.d/50_mesa.json registers our GLVND vendor
# with zero dpkg conflict against libegl-mesa0.
install -m 0644 "${EXTRACT_DIR}/usr/local/share/glvnd/egl_vendor.d/50_mesa.json" \
    "${PKG_ROOT}/etc/glvnd/egl_vendor.d/50_mesa.json"
if [ -d "${EXTRACT_DIR}/usr/local/share/drirc.d" ]; then
    cp -a "${EXTRACT_DIR}/usr/local/share/drirc.d" "${PKG_ROOT}/usr/local/share/"
fi

# Register /usr/local/lib/aarch64-linux-gnu ahead of /usr/lib/aarch64-linux-gnu
# so GLVND vendor libs (libEGL_mesa.so.0, libGLX_mesa.so.0), libgbm, and
# panfrost DRI drivers resolve cleanly without LD_LIBRARY_PATH while preserving
# system libglvnd0 / libGLdispatch.so.0 TLS dispatch.
# Do NOT symlink panfrost_icd.aarch64.json into /usr/share/vulkan/icd.d/:
# the Vulkan loader already scans /usr/local/share/vulkan/icd.d/ via default
# XDG_DATA_DIRS, and a second symlink causes duplicate GPU0/GPU1 enumeration.
printf '/usr/local/lib/aarch64-linux-gnu\n' >"${PKG_ROOT}/etc/ld.so.conf.d/00-s922x-j-mesa.conf"
chmod 0644 "${PKG_ROOT}/etc/ld.so.conf.d/00-s922x-j-mesa.conf"

cat >"${PKG_ROOT}/DEBIAN/conffiles" <<'EOF'
/etc/glvnd/egl_vendor.d/50_mesa.json
/etc/ld.so.conf.d/00-s922x-j-mesa.conf
EOF

cat >"${PKG_ROOT}/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "configure" ]; then
    ldconfig
fi
EOF
chmod 0755 "${PKG_ROOT}/DEBIAN/postinst"

cat >"${PKG_ROOT}/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "remove" ] || [ "$1" = "purge" ]; then
    ldconfig
fi
EOF
chmod 0755 "${PKG_ROOT}/DEBIAN/postrm"

INSTALLED_SIZE=$(du -sk "${PKG_ROOT}/usr" "${PKG_ROOT}/etc" | awk '{s+=$1} END {print s}')

cat >"${PKG_ROOT}/DEBIAN/control" <<EOF
Package: s922x-j-mesa-panvk
Version: ${VERSION}
Section: libs
Priority: optional
Architecture: arm64
Depends: libc6, libdisplay-info1, libdrm2, libegl1, libelf1t64 | libelf1, libexpat1, libgles2, libglvnd0, libstdc++6, libvulkan1, libwayland-client0, libwayland-server0, libx11-6, libx11-xcb1, libxcb-dri3-0, libxcb-glx0, libxcb-present0, libxcb-randr0, libxcb-shm0, libxcb-sync1, libxcb-xfixes0, libxext6, libxfixes3, libxshmfence1, libxxf86vm1, libzstd1, zlib1g
Installed-Size: ${INSTALLED_SIZE}
Maintainer: S922X-J Maintainers <releases@s922x-j.github.io>
Homepage: https://github.com/S922X-J/mesa
Description: Mesa Panfrost + panvk Bifrost v7 (Mali-G52) runtime for Ugoos AM6B+
 Installs S922X-J/mesa (panvk-bifrost-v7) under /usr/local/lib/aarch64-linux-gnu
 with ld.so.conf.d priority and system Vulkan ICD registration, enabling Vulkan
 1.3 panvk and Panfrost OpenGL ES on Mali-G52 (0x7212) with zero environment
 variables and zero file conflicts with stock Ubuntu Noble Mesa packages.
 Zero userspace Dolby Vision code.
EOF

OUT_DEB="${OUT_DIR}/s922x-j-mesa-panvk_${VERSION}_arm64.deb"
dpkg-deb --root-owner-group --build "${PKG_ROOT}" "${OUT_DEB}"
echo "==> Built ${OUT_DEB}"
