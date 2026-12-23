#!/usr/bin/env bash
# Build the HDMI input driver in this folder (rk628-hdmiin.ko) against the kernel in
# linux/build-docker.sh's work volume. Run it after `VARIANT=desk3 linux/build-docker.sh`
# (build-all.sh does both). Nothing is downloaded: the source is this folder.
#   linux/hdmiin/build.sh   ->   out/linux-desk3/hdmiin/rk628-hdmiin.ko
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
VARIANT=${VARIANT:-desk3}
[ "$VARIANT" = desk3 ] || { echo "the HDMI input driver is built for the desk3 kernel only"; exit 2; }
OUT=$HERE/../../out/linux-$VARIANT/hdmiin
rm -rf "$OUT"; mkdir -p "$OUT"
case "$(uname -m)" in arm64|aarch64) TAG=hy300-build:arm64;; *) TAG=hy300-build:x86;; esac
# The build writes its object files next to the source, so it works on a copy inside the container.
docker run --rm --network none -e HU="$(id -u)" -e HG="$(id -g)" -v "hy300-build-$VARIANT-work:/build" -v "$HERE:/src:ro" -v "$OUT:/o" \
	"$TAG" bash -c "set -e -o pipefail; mkdir -p /w && cp -r /src/. /w/ && find /w \( -name '*.o' -o -name '*.ko' -o -name '*.mod' -o -name '*.mod.c' -o -name '.*.cmd' \) -delete;
	K=\$(ls -d /build/linux-*); make -C \$K ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O=/build/kbuild M=/w -j\$(nproc) modules 2>&1 | tail -n 15;
	[ -f /w/rk628-hdmiin.ko ] || { echo 'the HDMI input driver was not built'; exit 1; };
	cp /w/rk628-hdmiin.ko /o/; ls -l /o; strings /o/rk628-hdmiin.ko | grep vermagic=;
	chown -R \$HU:\$HG /o 2>/dev/null || true"
