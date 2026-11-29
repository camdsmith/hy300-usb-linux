#!/usr/bin/env bash
# Build the Seekwave SWT6621S Wi-Fi/BT modules (github.com/retro98boy/swt6621s, GPL-2.0) against
# the kernel in linux/build-docker.sh's work volume (run it after `VARIANT=desk3 linux/build-docker.sh`;
# the TXCZ board's module is a Seekwave SWT6621S, SDIO 1ffe:6621).
# The source is a pinned GitHub tarball, checked by sha256; nothing is fetched inside the build.
#   [VARIANT=desk3|card] linux/wifi/build-swt6621s.sh TARBALL  -> out/linux-$VARIANT/wifi/{*.ko, firmware/}
#   TARBALL: curl -L -o swt6621s.tar.gz https://api.github.com/repos/retro98boy/swt6621s/tarball/<SHA_COMMIT below>
#   (build-all.sh downloads and checks it for you). The firmware files are Seekwave's binaries, shipped
#   in the driver repository without a licence of their own; they are copied as they are.
set -euo pipefail
SHA_COMMIT=e49829a8919391af5d564245b3292544480bbb16
SHA_TAR=9ee492ffc0db8070eaa875b8f9e2c9f511d485d169bb3d9475661eff33e056f2
TAR=${1:?tarball: gh api repos/retro98boy/swt6621s/tarball/$SHA_COMMIT > swt6621s-$SHA_COMMIT.tar.gz}
[ "$( (sha256sum "$TAR" 2>/dev/null || shasum -a 256 "$TAR") | cut -d' ' -f1)" = "$SHA_TAR" ] || { echo "tarball hash mismatch"; exit 2; }
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
VARIANT=${VARIANT:-desk3}
case "$VARIANT" in card|desk3) ;; *) echo "VARIANT must be card or desk3"; exit 2;; esac
OUT=$HERE/../../out/linux-$VARIANT/wifi
rm -rf "$OUT"; mkdir -p "$OUT"
case "$(uname -m)" in arm64|aarch64) TAG=hy300-build:arm64;; *) TAG=hy300-build:x86;; esac
docker run --rm -e HU="$(id -u)" -e HG="$(id -g)" -v hy300-build-$VARIANT-work:/build -v "$(cd "$(dirname "$TAR")" && pwd)":/t:ro -v "$OUT":/o \
	"$TAG" bash -c "set -e -o pipefail; mkdir -p /w && tar xzf /t/$(basename "$TAR") -C /w; S=\$(ls -d /w/*/src);
	K=\$(ls -d /build/linux-*); make -C \$K ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O=/build/kbuild M=\$S -j\$(nproc) modules 2>&1 | tail -n 15;
	find \$S -name '*.ko' -exec cp {} /o/ \; ; cp -r \$S/../firmware /o/firmware;
	ls /o/*.ko >/dev/null 2>&1 || { echo 'no Wi-Fi modules were built'; exit 1; }; ls -l /o; for k in /o/*.ko; do modinfo \$k 2>/dev/null | grep -E '^vermagic' || strings \$k | grep -m1 vermagic=; done;
	chown -R \$HU:\$HG /o 2>/dev/null || true"
