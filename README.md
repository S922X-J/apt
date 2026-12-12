# S922X-J Signed APT Repository (`https://s922x-j.github.io/apt`)

Signed Ubuntu 24.04 (`noble`) `arm64` APT repository for the **Ugoos AM6B+
(Amlogic S922X-J / G12B)** mainline Linux bring-up.

All packages contain **zero proprietary binaries** and **zero userspace Dolby
Vision logic** (Dolby Vision / FEL / HDR10+ processing is strictly owned by
`S922X-J/linux` in the kernel).

## Archive Signing Key

- **UID:** `S922X-J Archive Signing Key <releases@s922x-j.github.io>`
- **Algorithm:** Ed25519 (`2026-12-12`, expires `2028-12-11`)
- **Fingerprint:** `A0C2 E72F D2A1 D2DF B549 EB84 0EE2 EEF2 B2B4 12AB`
- **Public key:** [`keys/s922x-j-archive-keyring.gpg`](keys/s922x-j-archive-keyring.gpg) ([ASCII-armored](keys/s922x-j-archive-keyring.asc))

## Quick Setup (Armbian Noble / Ubuntu 24.04 arm64)

```sh
sudo install -d -m 0755 /usr/share/keyrings
curl -fsSL https://s922x-j.github.io/apt/s922x-j-archive-keyring.gpg \
  | sudo tee /usr/share/keyrings/s922x-j-archive-keyring.gpg >/dev/null

cat <<'EOF' | sudo tee /etc/apt/sources.list.d/s922x-j.sources >/dev/null
Types: deb
URIs: https://s922x-j.github.io/apt
Suites: noble
Components: main
Architectures: arm64
Signed-By: /usr/share/keyrings/s922x-j-archive-keyring.gpg
EOF

sudo apt-get update
sudo apt-get install -y s922x-j-archive-keyring s922x-j-alsa-ucm-conf s922x-j-mesa-panvk ffmpeg
```

## Published Packages (`noble/main`, `arm64` + `all`)

| Package | Arch | Upstream Source | Packaging Strategy |
| :--- | :--- | :--- | :--- |
| **`s922x-j-archive-keyring`** | `all` | `S922X-J/apt` | Installs `/usr/share/keyrings/s922x-j-archive-keyring.gpg`, DEB822 `/etc/apt/sources.list.d/s922x-j.sources`, and `/etc/apt/preferences.d/s922x-j.pref` (`Origin: S922X-J`, priority `650`). |
| **`s922x-j-alsa-ucm-conf`** | `all` | `S922X-J/alsa-ucm-conf` (`ugoos-am6b-plus`) | Additive `/usr/share/alsa/ucm2/Amlogic/ugoos-am6b-plus/*` + `conf.d/axg-sound-card/UGOOS-AM6B-PLUS.conf` (`Enhances: alsa-ucm-conf`, zero file conflicts with Ubuntu `alsa-ucm-conf`). |
| **`s922x-j-mesa-panvk`** | `arm64` | `S922X-J/mesa` (`panvk-bifrost-v7` nightly) | Self-contained `/usr/local/lib/aarch64-linux-gnu` runtime + `/etc/ld.so.conf.d/00-s922x-j-mesa.conf` + `/usr/local/share/vulkan/icd.d/panfrost_icd.aarch64.json` (auto-discovered via default `XDG_DATA_DIRS`). Zero file conflicts with Ubuntu Mesa packages; survives `apt upgrade`; zero env vars required for `vulkaninfo`. |
| **`ffmpeg` + `libav*`** | `arm64` | Ubuntu Noble `ffmpeg` 6.1.1 + `S922X-J/linux-ugoos-am6b` `patches/ffmpeg/` | Native Ubuntu Noble rebuild with generic V4L2-M2M `VIDIOC_EXPBUF` `DRM_PRIME` + Amlogic `AM21C10`/`AM21C` scatter FBC (`+am6b1` version suffix, priority `650`, zero DV code). |

## Repository Publishing & Secrets

`.github/workflows/publish-apt.yml` runs natively on `ubuntu-24.04-arm`:

1. Builds/stages all `.deb` packages into `pool/main/`.
2. Generates `dists/noble/main/binary-arm64/Packages{,.gz,.xz}` and `dists/noble/Release` via `apt-ftparchive`.
3. Signs `Release` -> `InRelease` + `Release.gpg` inside an ephemeral `GNUPGHOME` using repository secrets `APT_GPG_PRIVATE_KEY` and `APT_GPG_PASSPHRASE`, then verifies the signatures with `gpgv` against the committed `keys/s922x-j-archive-keyring.gpg`.
4. Publishes via a **single-commit orphan force-push** to `gh-pages` so binary `.deb` updates never accumulate git history bloat.

### Enabling GitHub Pages

In repository Settings -> Pages, set Source = **Deploy from a branch**, Branch = **`gh-pages`** (`/` root). GitHub Pages then serves the signed APT repository directly at `https://s922x-j.github.io/apt/`.
