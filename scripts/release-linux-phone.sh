#!/usr/bin/env bash
# Publish the built Linux phone ZIP as a GitHub release asset.
#
#   GH_TOKEN=... bash scripts/release-linux-phone.sh
#
# The app catalogue points at this tag and file name. Keep them in sync.

set -euo pipefail

ROOT=${ROOT:-/root/ephone-linux}
ZIP=${ZIP:-$ROOT/ePhone-Linux-Phone-1.0.zip}
TAG=${TAG:-linux-phone-v1}
REPO=${REPO:-RunContainer-7/ePhone}
NAME=${NAME:-ePhone-Linux-Phone-1.0.zip}

: "${GH_TOKEN:?set GH_TOKEN to a token that can write releases}"
[ -f "$ZIP" ] || { echo "missing $ZIP" >&2; exit 1; }

if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    gh release create "$TAG" \
        --repo "$REPO" \
        --title "ePhone Linux Phone 1.0" \
        --notes "Debian 12 ARM64 with Phosh for the ePhone QEMU core. The bundled UEFI firmware loads Debian's EFI-stub kernel; no GRUB. Tested in QEMU; a physical-device boot is still pending."
fi

gh release upload "$TAG" "$ZIP" --repo "$REPO" --clobber
gh release view "$TAG" --repo "$REPO" --json assets \
    --jq '.assets[] | select(.name == "'"$NAME"'") | "asset=\(.name) size=\(.size) url=\(.url)"'
sha256sum "$ZIP"
