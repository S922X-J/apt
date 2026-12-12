#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Assemble, index, GPG-sign, and gpgv-verify a static Debian/Ubuntu APT
# repository (suite: noble, component: main, arch: arm64 + all) ready for
# single-commit orphan publication to GitHub Pages (gh-pages).
#
# Required env vars when signing (SIGN=1, default):
#   APT_GPG_PRIVATE_KEY  ASCII-armored Ed25519/OpenPGP private signing key
#   APT_GPG_PASSPHRASE   Passphrase for APT_GPG_PRIVATE_KEY (may be empty if key has none)
# Set SIGN=0 for unsigned local dry-run structural tests only.

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd -P)
REPO_ROOT=$(cd -- "${SCRIPT_DIR}/.." && pwd -P)

DEBS_DIR="${1:?Usage: $0 DEBS_DIR OUT_REPO_DIR}"
OUT_REPO_DIR="${2:?Usage: $0 DEBS_DIR OUT_REPO_DIR}"
SUITE="${SUITE:-noble}"
COMPONENT="${COMPONENT:-main}"
ARCH="${ARCH:-arm64}"
SIGN="${SIGN:-1}"

PUB_GPG="${REPO_ROOT}/keys/s922x-j-archive-keyring.gpg"
PUB_ASC="${REPO_ROOT}/keys/s922x-j-archive-keyring.asc"
WEB_INDEX="${REPO_ROOT}/web/index.html"

[ -f "${PUB_GPG}" ] || { echo "ERROR: missing public keyring ${PUB_GPG}" >&2; exit 1; }
[ -f "${PUB_ASC}" ] || { echo "ERROR: missing armored public key ${PUB_ASC}" >&2; exit 1; }
[ -d "${DEBS_DIR}" ] || { echo "ERROR: missing debs directory ${DEBS_DIR}" >&2; exit 1; }

rm -rf -- "${OUT_REPO_DIR}"
mkdir -p \
    "${OUT_REPO_DIR}/pool/${COMPONENT}" \
    "${OUT_REPO_DIR}/dists/${SUITE}/${COMPONENT}/binary-${ARCH}"

shopt -s nullglob
DEBS=("${DEBS_DIR}"/*.deb)
if [ "${#DEBS[@]}" -eq 0 ]; then
    echo "ERROR: no .deb files found in ${DEBS_DIR}" >&2
    exit 1
fi

for deb in "${DEBS[@]}"; do
    base=$(basename -- "${deb}")
    pkg=$(dpkg-deb -f "${deb}" Package)
    prefix=$(printf '%s' "${pkg}" | cut -c1)
    if [[ "${pkg}" == lib* ]]; then
        prefix=$(printf '%s' "${pkg}" | cut -c1-4)
    fi
    dest_dir="${OUT_REPO_DIR}/pool/${COMPONENT}/${prefix}/${pkg}"
    mkdir -p -- "${dest_dir}"
    cp -p -- "${deb}" "${dest_dir}/${base}"
done

BIN_DIR="dists/${SUITE}/${COMPONENT}/binary-${ARCH}"
(
    cd -- "${OUT_REPO_DIR}"
    apt-ftparchive packages "pool/${COMPONENT}" > "${BIN_DIR}/Packages"
    gzip -9nc "${BIN_DIR}/Packages" > "${BIN_DIR}/Packages.gz"
    xz -9c "${BIN_DIR}/Packages" > "${BIN_DIR}/Packages.xz"

    tmp_release=$(mktemp)
    apt-ftparchive \
        -o "APT::FTPArchive::Release::Origin=S922X-J" \
        -o "APT::FTPArchive::Release::Label=S922X-J AM6B+ Noble" \
        -o "APT::FTPArchive::Release::Suite=${SUITE}" \
        -o "APT::FTPArchive::Release::Codename=${SUITE}" \
        -o "APT::FTPArchive::Release::Architectures=${ARCH}" \
        -o "APT::FTPArchive::Release::Components=${COMPONENT}" \
        -o "APT::FTPArchive::Release::Description=Signed Ubuntu Noble arm64 packages for Ugoos AM6B+ (S922X-J)" \
        release "dists/${SUITE}" > "${tmp_release}"
    mv -f "${tmp_release}" "dists/${SUITE}/Release"
    chmod 0644 "dists/${SUITE}/Release"
)

if [ "${SIGN}" = "1" ]; then
    [ -n "${APT_GPG_PRIVATE_KEY:-}" ] || { echo "ERROR: APT_GPG_PRIVATE_KEY is unset" >&2; exit 1; }

    GNUPGHOME=$(mktemp -d)
    chmod 0700 "${GNUPGHOME}"
    export GNUPGHOME
    trap 'rm -rf -- "${GNUPGHOME}"' EXIT

    printf '%s\n' "${APT_GPG_PRIVATE_KEY}" | gpg --batch --import 2>&1 | sed '/^gpg: key /!d'

    KEY_FP=$(gpg --list-secret-keys --with-colons | awk -F: '/^fpr:/ {print $10; exit}')
    [ -n "${KEY_FP}" ] || { echo "ERROR: failed to locate imported secret signing key fingerprint" >&2; exit 1; }
    echo "==> Signing Release with key fingerprint ${KEY_FP}"

    PASS_ARGS=()
    if [ -n "${APT_GPG_PASSPHRASE:-}" ]; then
        PASS_ARGS=(--pinentry-mode loopback --passphrase-fd 0)
    fi

    printf '%s\n' "${APT_GPG_PASSPHRASE:-}" | gpg --batch --yes --armor --detach-sign \
        --digest-algo SHA512 --local-user "${KEY_FP}" "${PASS_ARGS[@]}" \
        -o "${OUT_REPO_DIR}/dists/${SUITE}/Release.gpg" \
        "${OUT_REPO_DIR}/dists/${SUITE}/Release"

    printf '%s\n' "${APT_GPG_PASSPHRASE:-}" | gpg --batch --yes --clearsign \
        --digest-algo SHA512 --local-user "${KEY_FP}" "${PASS_ARGS[@]}" \
        -o "${OUT_REPO_DIR}/dists/${SUITE}/InRelease" \
        "${OUT_REPO_DIR}/dists/${SUITE}/Release"

    echo "==> Verifying Release.gpg and InRelease against committed public keyring"
    gpgv --keyring "${PUB_GPG}" \
        "${OUT_REPO_DIR}/dists/${SUITE}/Release.gpg" \
        "${OUT_REPO_DIR}/dists/${SUITE}/Release"
    gpgv --keyring "${PUB_GPG}" \
        "${OUT_REPO_DIR}/dists/${SUITE}/InRelease"
fi

# Publish public keyring, landing page, and .nojekyll at gh-pages root
install -m 0644 "${PUB_GPG}" "${OUT_REPO_DIR}/s922x-j-archive-keyring.gpg"
install -m 0644 "${PUB_ASC}" "${OUT_REPO_DIR}/s922x-j-archive-keyring.asc"
if [ -f "${WEB_INDEX}" ]; then
    install -m 0644 "${WEB_INDEX}" "${OUT_REPO_DIR}/index.html"
fi
: > "${OUT_REPO_DIR}/.nojekyll"

echo "==> APT repository ready at ${OUT_REPO_DIR}"
find "${OUT_REPO_DIR}/dists" "${OUT_REPO_DIR}/pool" -maxdepth 4 -type f | sort
