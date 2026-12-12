#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Build and package patched wlroots 0.19.x (DRM atomic OVERLAY direct-scanout +
# Wayland explicit sync) and cage v0.2.x for Ubuntu 24.04 (noble) arm64.
#
# Installs runtime libraries into a private RPATH directory
# (/usr/local/lib/s922x-j-wlroots) and /usr/local/bin/cage so there are zero
# file or ABI conflicts with Ubuntu's system libwlroots12, libwayland-server,
# libpixman-1, /usr/bin/cage, or s922x-j-mesa-panvk.
#
# Usage:
#   build-wlroots-cage-deb.sh OUT_DIR PATCHES_ROOT [VERSION] [WORK_DIR]
#
# Environment overrides:
#   WLR_TAG       wlroots git ref (default: 0.19.3)
#   CAGE_TAG      cage git ref (default: v0.2.1)
#   WLR_REPO      wlroots git URL
#   CAGE_REPO     cage git URL
#   INSTALL_DEPS  set to 1 to run apt-get install of build dependencies (default: 0)

set -euo pipefail

OUT_DIR="${1:?Usage: $0 OUT_DIR PATCHES_ROOT [VERSION] [WORK_DIR]}"
PATCHES_ROOT="${2:?Usage: $0 OUT_DIR PATCHES_ROOT [VERSION] [WORK_DIR]}"
PKG_VERSION="${3:-}"
WORK_DIR="${4:-}"

WLR_PATCH_DIR="${PATCHES_ROOT}/wlroots"
CAGE_PATCH_DIR="${PATCHES_ROOT}/cage"

[ -f "${WLR_PATCH_DIR}/series" ] || { echo "ERROR: missing ${WLR_PATCH_DIR}/series" >&2; exit 1; }
[ -f "${CAGE_PATCH_DIR}/series" ] || { echo "ERROR: missing ${CAGE_PATCH_DIR}/series" >&2; exit 1; }

WLR_TAG="${WLR_TAG:-0.19.3}"
CAGE_TAG="${CAGE_TAG:-v0.2.1}"
WLR_REPO="${WLR_REPO:-https://gitlab.freedesktop.org/wlroots/wlroots.git}"
CAGE_REPO="${CAGE_REPO:-https://github.com/cage-kiosk/cage.git}"
INSTALL_DEPS="${INSTALL_DEPS:-0}"

ARCH=$(dpkg --print-architecture)
PRIVATE_LIBDIR="/usr/local/lib/s922x-j-wlroots"
CPU_FLAGS="-O2 -march=armv8-a+crc+crypto -mtune=cortex-a73.cortex-a53"
if [ "${ARCH}" != "arm64" ]; then
    CPU_FLAGS="-O2"
fi

if [ -z "${PKG_VERSION}" ]; then
    PATCH_HASH=$(
        (
            cat "${WLR_PATCH_DIR}/series" "${CAGE_PATCH_DIR}/series"
            while IFS= read -r p; do
                [ -z "${p}" ] || [[ "${p}" == \#* ]] && continue
                cat "${WLR_PATCH_DIR}/${p}"
            done < "${WLR_PATCH_DIR}/series"
            while IFS= read -r p; do
                [ -z "${p}" ] || [[ "${p}" == \#* ]] && continue
                cat "${CAGE_PATCH_DIR}/${p}"
            done < "${CAGE_PATCH_DIR}/series"
        ) | sha256sum | awk '{print substr($1,1,8)}'
    )
    DATE_STAMP=$(date -u +%Y%m%d%H%M)
    CAGE_VER="${CAGE_TAG#v}"
    PKG_VERSION="${WLR_TAG}+cage${CAGE_VER}+s922xj.${DATE_STAMP}.${PATCH_HASH}-1"
fi

if [ "${INSTALL_DEPS}" -eq 1 ]; then
    echo "==> Installing Ubuntu Noble wlroots/cage build dependencies"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y --no-install-recommends \
        ca-certificates git meson ninja-build pkg-config gcc g++ \
        glslang-tools hwdata dpkg-dev binutils \
        libdrm-dev libegl-dev libgbm-dev libgles2-mesa-dev libglvnd-dev \
        libinput-dev liblcms2-dev libpixman-1-dev libseat-dev \
        libudev-dev libvulkan-dev libwayland-dev libxkbcommon-dev \
        libdisplay-info-dev libexpat1-dev libxml2-dev \
        wayland-protocols
fi

CLEAN_WORK=0
if [ -z "${WORK_DIR}" ]; then
    WORK_DIR=$(mktemp -d)
    CLEAN_WORK=1
    trap 'rm -rf -- "${WORK_DIR}"' EXIT
else
    mkdir -p -- "${WORK_DIR}"
fi
mkdir -p -- "${OUT_DIR}"

WLR_SRC="${WORK_DIR}/wlroots-${WLR_TAG}"
CAGE_SRC="${WORK_DIR}/cage-${CAGE_TAG}"
STAGE_ROOT="${WORK_DIR}/stage"
rm -rf "${WLR_SRC}" "${CAGE_SRC}" "${STAGE_ROOT}"

echo "==> Cloning wlroots ${WLR_TAG}"
git clone --depth 1 --branch "${WLR_TAG}" "${WLR_REPO}" "${WLR_SRC}"
while IFS= read -r patch; do
    [ -z "${patch}" ] && continue
    [[ "${patch}" == \#* ]] && continue
    echo "  Applying wlroots/${patch}"
    git -C "${WLR_SRC}" apply --check "${WLR_PATCH_DIR}/${patch}"
    git -C "${WLR_SRC}" apply "${WLR_PATCH_DIR}/${patch}"
done < "${WLR_PATCH_DIR}/series"

echo "==> Cloning cage ${CAGE_TAG}"
git clone --depth 1 --branch "${CAGE_TAG}" "${CAGE_REPO}" "${CAGE_SRC}"
while IFS= read -r patch; do
    [ -z "${patch}" ] && continue
    [[ "${patch}" == \#* ]] && continue
    echo "  Applying cage/${patch}"
    git -C "${CAGE_SRC}" apply --check "${CAGE_PATCH_DIR}/${patch}"
    git -C "${CAGE_SRC}" apply "${CAGE_PATCH_DIR}/${patch}"
done < "${CAGE_PATCH_DIR}/series"

# Ubuntu 24.04 Noble ships wayland 1.22 and pixman 0.42.2; wlroots 0.19 needs
# wayland >= 1.23.1, wayland-protocols >= 1.41, and pixman >= 0.43.0.
FALLBACKS=()
if ! pkg-config --atleast-version=1.23.1 wayland-server; then
    FALLBACKS+=("wayland")
fi
if ! pkg-config --atleast-version=1.41 wayland-protocols; then
    FALLBACKS+=("wayland-protocols")
fi
if ! pkg-config --atleast-version=0.43.0 pixman-1; then
    FALLBACKS+=("pixman")
fi
FALLBACK_ARG=()
if [ "${#FALLBACKS[@]}" -gt 0 ]; then
    IFS=,
    FALLBACK_ARG=("-Dforce_fallback_for=${FALLBACKS[*]}")
    unset IFS
fi

echo "==> Building wlroots ${WLR_TAG} (private libdir=${PRIVATE_LIBDIR})"
CFLAGS="${CPU_FLAGS}" \
LDFLAGS="-Wl,-rpath,${PRIVATE_LIBDIR}" \
meson setup "${WLR_SRC}/build" "${WLR_SRC}" \
    --prefix=/usr/local \
    --libdir="${PRIVATE_LIBDIR#/usr/local/}" \
    --buildtype=release \
    --wrap-mode=default \
    -Dwerror=true \
    -Dbackends=drm,libinput \
    -Drenderers=gles2,vulkan \
    -Dallocators=gbm \
    -Dsession=enabled \
    -Dxwayland=disabled \
    -Dlibliftoff=disabled \
    -Dexamples=false \
    "${FALLBACK_ARG[@]}"
ninja -C "${WLR_SRC}/build" -j"$(nproc)"
DESTDIR="${STAGE_ROOT}" ninja -C "${WLR_SRC}/build" install

STAGE_PC="${WORK_DIR}/stage-pc"
rm -rf "${STAGE_PC}"
mkdir -p "${STAGE_PC}"
cp -f "${STAGE_ROOT}${PRIVATE_LIBDIR}/pkgconfig/"*.pc "${STAGE_PC}/"
if [ -d "${STAGE_ROOT}/usr/local/share/pkgconfig" ]; then
    cp -f "${STAGE_ROOT}/usr/local/share/pkgconfig/"*.pc "${STAGE_PC}/"
fi
for pc in "${STAGE_PC}/"*.pc; do
    sed -i "s|^prefix=/usr/local|prefix=${STAGE_ROOT}/usr/local|" "${pc}"
done

echo "==> Building cage ${CAGE_TAG}"
PKG_CONFIG_PATH="${STAGE_PC}${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}" \
CFLAGS="${CPU_FLAGS} -I${STAGE_ROOT}/usr/local/include" \
LDFLAGS="-L${STAGE_ROOT}${PRIVATE_LIBDIR} -Wl,-rpath,${PRIVATE_LIBDIR} -Wl,-rpath-link,${STAGE_ROOT}${PRIVATE_LIBDIR}" \
meson setup "${CAGE_SRC}/build" "${CAGE_SRC}" \
    --prefix=/usr/local \
    --buildtype=release \
    -Dwerror=true
ninja -C "${CAGE_SRC}/build" -j"$(nproc)"
DESTDIR="${STAGE_ROOT}" ninja -C "${CAGE_SRC}/build" install

PKG_ROOT="${WORK_DIR}/deb-pkg"
rm -rf "${PKG_ROOT}"
mkdir -p "${PKG_ROOT}/DEBIAN"
cp -a "${STAGE_ROOT}/." "${PKG_ROOT}/"

# Strip build/development files pulled in by wlroots and its fallback subprojects
# (wayland, wayland-protocols, pixman) so this runtime package never ships
# /usr/local/bin/wayland-scanner, /usr/local/include/*, pkgconfig, or static libs.
rm -rf \
    "${PKG_ROOT}/usr/local/include" \
    "${PKG_ROOT}/usr/local/share/wayland-protocols" \
    "${PKG_ROOT}/usr/local/share/wayland" \
    "${PKG_ROOT}/usr/local/share/pkgconfig" \
    "${PKG_ROOT}/usr/local/share/aclocal" \
    "${PKG_ROOT}${PRIVATE_LIBDIR}/pkgconfig"
find "${PKG_ROOT}/usr/local/bin" -mindepth 1 -maxdepth 1 ! -name 'cage' -exec rm -rf {} +
find "${PKG_ROOT}${PRIVATE_LIBDIR}" -type f \( -name '*.a' -o -name '*.la' \) -delete

# Automated packaging guards: private RPATH isolation, zero dev leaks,
# zero system/Mesa conflicts, and zero LLVM runtime bloat.
CAGE_BIN="${PKG_ROOT}/usr/local/bin/cage"
[ -x "${CAGE_BIN}" ] || { echo "ERROR: missing ${CAGE_BIN}" >&2; exit 1; }
if ! readelf -d "${CAGE_BIN}" | grep -Eq "(RUNPATH|RPATH).*${PRIVATE_LIBDIR}"; then
    echo "ERROR: ${CAGE_BIN} missing RUNPATH/RPATH ${PRIVATE_LIBDIR}" >&2
    readelf -d "${CAGE_BIN}" >&2
    exit 1
fi

for forbidden_path in \
    "${PKG_ROOT}/usr/lib" \
    "${PKG_ROOT}/usr/bin" \
    "${PKG_ROOT}/usr/local/lib/aarch64-linux-gnu" \
    "${PKG_ROOT}/usr/local/bin/wayland-scanner" \
    "${PKG_ROOT}/usr/local/include" \
    "${PKG_ROOT}/usr/local/share/wayland-protocols" \
    "${PKG_ROOT}/usr/local/share/pkgconfig" \
    "${PKG_ROOT}${PRIVATE_LIBDIR}/pkgconfig"; do
    if [ -e "${forbidden_path}" ]; then
        echo "ERROR: staged package contains forbidden path ${forbidden_path}" >&2
        exit 1
    fi
done

if find "${PKG_ROOT}" -type f \( -name '*.a' -o -name '*.pc' -o -name '*.h' \) | grep -q .; then
    echo "ERROR: staged runtime package contains leaked development files:" >&2
    find "${PKG_ROOT}" -type f \( -name '*.a' -o -name '*.pc' -o -name '*.h' \) >&2
    exit 1
fi

while IFS= read -r -d '' elf; do
    if readelf -d "${elf}" 2>/dev/null | grep -E 'NEEDED.*lib(LLVM|clang)'; then
        echo "ERROR: unexpected LLVM runtime dependency in ${elf}" >&2
        exit 1
    fi
done < <(find "${PKG_ROOT}" -type f \( -name 'cage' -o -name '*.so*' \) -print0)

INSTALLED_SIZE=$(du -sk "${PKG_ROOT}" | awk '{print $1}')
cat > "${PKG_ROOT}/DEBIAN/control" <<EOF
Package: s922x-j-wlroots-cage
Version: ${PKG_VERSION}
Section: x11
Priority: optional
Architecture: ${ARCH}
Installed-Size: ${INSTALLED_SIZE}
Depends: libc6, libdrm2, libegl1, libgbm1, libgles2, libinput10, liblcms2-2, libseat1, libudev1, libvulkan1, libxkbcommon0, libdisplay-info1 | libdisplay-info2
Maintainer: S922X-J Maintainers <releases@s922x-j.github.io>
Homepage: https://github.com/S922X-J/linux-ugoos-am6b
Description: Patched wlroots 0.19 + cage Wayland kiosk with DRM overlay scanout and explicit sync
 Upstreamable wlroots ${WLR_TAG} and cage ${CAGE_TAG} installed into an isolated
 /usr/local/lib/s922x-j-wlroots RPATH prefix and /usr/local/bin/cage with zero
 file conflicts against Ubuntu system packages or s922x-j-mesa-panvk.
 .
 Enables generic DRM/KMS atomic OVERLAY/underlay direct scanout for
 linux-dmabuf-v1 video buffers beneath alpha PRIMARY planes, plus Wayland
 explicit synchronization (wp_linux_drm_syncobj_v1). Zero vendor quirks or
 userspace Dolby Vision code.
EOF

DEB_PATH="${OUT_DIR}/s922x-j-wlroots-cage_${PKG_VERSION}_${ARCH}.deb"
dpkg-deb --root-owner-group --build "${PKG_ROOT}" "${DEB_PATH}"
echo "==> Built ${DEB_PATH}"

if [ "${CLEAN_WORK}" -eq 1 ]; then
    rm -rf -- "${WORK_DIR}"
fi
