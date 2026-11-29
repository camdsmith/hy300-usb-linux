#!/usr/bin/env bash
# Build the kernel, device trees and FIT images in Docker, on a Linux host (x86-64 or arm64) or a Mac
# with Docker (Docker Desktop or colima).
#
#   VARIANT=desk3 linux/build-docker.sh        ->  out/linux-desk3/  (Image, *.dtb, SHA256SUMS, ...)
#
# desk3 is the kernel the USB stick boots (the others are for other boot routes and need no build
# for the stick). linux/build.sh runs inside the container: it downloads the kernel tarball, checks
# its signature against the pinned stable-kernel key, applies linux/patches, and stops on any check.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
VARIANT=${VARIANT:-desk3}
KVER=${KVER:-6.18.65}
case "$VARIANT" in v1|mini|mininet|card|stock|desk3) ;; *) echo "VARIANT must be v1, mini, mininet, card, stock or desk3"; exit 2;; esac
case "$(uname -m)" in
arm64|aarch64) DF=Dockerfile.arm64; TAG=hy300-build:arm64;;
*) DF=Dockerfile; TAG=hy300-build:x86;;
esac
NAME=hy300-build-$VARIANT
VOL=hy300-build-$VARIANT-work
docker build -t "$TAG" -f "$HERE/$DF" "$HERE"
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker volume create "$VOL" >/dev/null
docker create --name "$NAME" -e KVER="$KVER" -e VARIANT="$VARIANT" -v "$VOL:/build" "$TAG" bash /src/build.sh >/dev/null
TARFLAGS=()
tar --version 2>/dev/null | grep -q bsdtar && TARFLAGS=(--no-xattrs --no-mac-metadata --no-acls --no-fflags)
(cd "$HERE" && COPYFILE_DISABLE=1 tar ${TARFLAGS[@]+"${TARFLAGS[@]}"} -cf - Dockerfile Dockerfile.arm64 build.sh \
	kernel.fragment mini.fragment mininet.fragment card.fragment stock.fragment desk3.fragment check_dtb.py \
	dts its initramfs patches dtb-allowlist*.txt) | docker cp - "$NAME:/src"
docker start -a "$NAME"
OUT=$HERE/../out/linux-$VARIANT
mkdir -p "$OUT"
docker cp "$NAME:/build/out/." "$OUT/"
(cd "$OUT" && { command -v sha256sum >/dev/null && sha256sum -c SHA256SUMS || shasum -a 256 -c SHA256SUMS; })
echo "built: $OUT"
