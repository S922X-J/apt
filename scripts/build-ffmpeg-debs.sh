#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Build patched Ubuntu Noble arm64 FFmpeg 6.1.1 runtime .deb packages
# (+am6b1 suffix, generic V4L2-M2M DRM_PRIME + Amlogic AM21C/AM21C10,
# zero Dolby Vision code) using S922X-J/linux-ugoos-am6b's build-ffmpeg-noble.sh.

set -euo pipefail

OUT_DIR="${1:?Usage: $0 OUT_DIR FFMPEG_PATCH_DIR WORK_DIR [JOBS]}"
FFMPEG_PATCH_DIR="${2:?Usage: $0 OUT_DIR FFMPEG_PATCH_DIR WORK_DIR [JOBS]}"
WORK_DIR="${3:?Usage: $0 OUT_DIR FFMPEG_PATCH_DIR WORK_DIR [JOBS]}"
JOBS="${4:-$(nproc 2>/dev/null || echo 4)}"

HELPER="${FFMPEG_PATCH_DIR}/build-ffmpeg-noble.sh"
[ -f "${HELPER}" ] || { echo "ERROR: missing ${HELPER}" >&2; exit 1; }
mkdir -p -- "${OUT_DIR}" "${WORK_DIR}"

bash "${HELPER}" --work-dir "${WORK_DIR}" --jobs "${JOBS}"

SRC_OUT="${WORK_DIR}/src"
COUNT=0
shopt -s nullglob
for pkg in "${SRC_OUT}"/*.deb; do
    base=$(basename -- "${pkg}")
    case "${base}" in
        *-dbgsym_*|*-doc_*) continue ;;
        ffmpeg_*|libavcodec60_*|libavcodec-extra60_*|libavcodec-extra_*|libavdevice60_*|libavfilter9_*|libavfilter-extra9_*|libavfilter-extra_*|libavformat60_*|libavutil58_*|libpostproc57_*|libswresample4_*|libswscale7_*)
            cp -p -- "${pkg}" "${OUT_DIR}/${base}"
            COUNT=$((COUNT + 1))
            ;;
    esac
done

if [ "${COUNT}" -eq 0 ]; then
    echo "ERROR: no FFmpeg runtime .deb packages produced in ${SRC_OUT}" >&2
    ls -la "${SRC_OUT}" || true
    exit 1
fi

echo "==> Staged ${COUNT} FFmpeg runtime .deb packages in ${OUT_DIR}"
