#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Build s922x-j-alsa-ucm-conf_<version>_all.deb from S922X-J/alsa-ucm-conf.
# Additive overlay only (zero file conflicts with Ubuntu's alsa-ucm-conf).

set -euo pipefail

OUT_DIR="${1:?Usage: $0 OUT_DIR UCM_SRC_DIR [VERSION]}"
UCM_SRC_DIR="${2:?Usage: $0 OUT_DIR UCM_SRC_DIR [VERSION]}"
VERSION="${3:-}"

UCM_BOARD_DIR="${UCM_SRC_DIR}/ucm2/Amlogic/ugoos-am6b-plus"
UCM_CONF_LINK="${UCM_SRC_DIR}/ucm2/conf.d/axg-sound-card/UGOOS-AM6B-PLUS.conf"

[ -f "${UCM_BOARD_DIR}/HiFi.conf" ] || { echo "ERROR: missing ${UCM_BOARD_DIR}/HiFi.conf" >&2; exit 1; }
[ -f "${UCM_BOARD_DIR}/ugoos-am6b-plus.conf" ] || { echo "ERROR: missing ${UCM_BOARD_DIR}/ugoos-am6b-plus.conf" >&2; exit 1; }
[ -L "${UCM_CONF_LINK}" ] || [ -f "${UCM_CONF_LINK}" ] || { echo "ERROR: missing ${UCM_CONF_LINK}" >&2; exit 1; }

if [ -z "${VERSION}" ]; then
    SHORT_SHA=$(git -C "${UCM_SRC_DIR}" rev-parse --short=8 HEAD 2>/dev/null || echo "local")
    DATE_STAMP=$(date -u +%Y%m%d%H%M)
    VERSION="1.2.12+s922xj.${DATE_STAMP}.git${SHORT_SHA}"
fi

mkdir -p -- "${OUT_DIR}"
STAGE=$(mktemp -d)
trap 'rm -rf -- "${STAGE}"' EXIT

PKG_ROOT="${STAGE}/pkg"
mkdir -p \
    "${PKG_ROOT}/DEBIAN" \
    "${PKG_ROOT}/usr/share/alsa/ucm2/Amlogic/ugoos-am6b-plus" \
    "${PKG_ROOT}/usr/share/alsa/ucm2/conf.d/axg-sound-card"

install -m 0644 "${UCM_BOARD_DIR}/HiFi.conf" "${PKG_ROOT}/usr/share/alsa/ucm2/Amlogic/ugoos-am6b-plus/HiFi.conf"
install -m 0644 "${UCM_BOARD_DIR}/ugoos-am6b-plus.conf" "${PKG_ROOT}/usr/share/alsa/ucm2/Amlogic/ugoos-am6b-plus/ugoos-am6b-plus.conf"
ln -s "../../Amlogic/ugoos-am6b-plus/ugoos-am6b-plus.conf" \
    "${PKG_ROOT}/usr/share/alsa/ucm2/conf.d/axg-sound-card/UGOOS-AM6B-PLUS.conf"

INSTALLED_SIZE=$(du -sk "${PKG_ROOT}/usr" | awk '{print $1}')

cat >"${PKG_ROOT}/DEBIAN/control" <<EOF
Package: s922x-j-alsa-ucm-conf
Version: ${VERSION}
Section: sound
Priority: optional
Architecture: all
Multi-Arch: foreign
Depends: alsa-ucm-conf
Enhances: alsa-ucm-conf
Installed-Size: ${INSTALLED_SIZE}
Maintainer: S922X-J Maintainers <releases@s922x-j.github.io>
Homepage: https://github.com/S922X-J/alsa-ucm-conf
Description: Ugoos AM6B+ (S922X-J) ALSA UCM2 profiles
 Additive ALSA Use Case Manager 2 profiles for the Ugoos AM6B+ axg-sound-card
 (UGOOS-AM6B-PLUS): HDMI1 LPCM, HDMI2 IEC958/HBR passthrough, optical TOSLINK
 S/PDIF, and Everest ES8388 3.5 mm analog line out. Does not overwrite any
 files owned by Ubuntu's alsa-ucm-conf package.
EOF

OUT_DEB="${OUT_DIR}/s922x-j-alsa-ucm-conf_${VERSION}_all.deb"
dpkg-deb --root-owner-group --build "${PKG_ROOT}" "${OUT_DEB}"
echo "==> Built ${OUT_DEB}"
