#!/usr/bin/env bash
# Build the kernel and the device tree in Docker, on a Linux computer (x86-64 or arm64) or a Mac with
# a Docker engine.
#
#   linux/build-docker.sh        ->  out/kernel/  (Image, the device tree, kernel.config, SHA256SUMS, ...)
#
# linux/build.sh runs inside the container. Its work folder is the Docker volume hy300-kernel-work, so
# a second build is quick, and the Wi-Fi and HDMI drivers are built against the same kernel.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
KVER=${KVER:-6.18.65}
case "$(uname -m)" in
arm64|aarch64) DF=Dockerfile.arm64; TAG=hy300-build:arm64; PLAT=linux/arm64;;
*) DF=Dockerfile; TAG=hy300-build:x86; PLAT=linux/amd64;;
esac
NAME=hy300-kernel
VOL=hy300-kernel-work
docker build --platform "$PLAT" -t "$TAG" -f "$HERE/$DF" "$HERE"      # named, because the arm64 base may be here too
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker volume create "$VOL" >/dev/null
docker create --platform "$PLAT" --name "$NAME" -e KVER="$KVER" -v "$VOL:/build" "$TAG" bash /src/build.sh >/dev/null
TARFLAGS=()
tar --version 2>/dev/null | grep -q bsdtar && TARFLAGS=(--no-xattrs --no-mac-metadata --no-acls --no-fflags)
(cd "$HERE" && COPYFILE_DISABLE=1 tar ${TARFLAGS[@]+"${TARFLAGS[@]}"} -cf - build.sh kernel.fragment \
	check_dtb.py check_pinvolt.py dtb-allowlist.txt dts initramfs patches) | docker cp - "$NAME:/src"
docker start -a "$NAME"
OUT=$HERE/../out/kernel
mkdir -p "$OUT"
docker cp "$NAME:/build/out/." "$OUT/"
(cd "$OUT" && { command -v sha256sum >/dev/null && sha256sum -c SHA256SUMS || shasum -a 256 -c SHA256SUMS; })
echo "built: $OUT"
