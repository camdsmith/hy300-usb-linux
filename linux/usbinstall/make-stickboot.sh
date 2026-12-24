#!/usr/bin/env bash
# Build the HY300 (TXCZ board) stick boot package: the files that go on the stick's FAT
# partition (HY300U3). Nothing here touches a disk or the projector.
#
#   linux/usbinstall/make-stickboot.sh OUTDIR RECOVERY_IMG
#
# RECOVERY_IMG: our kernel + the TXCZ tree as an Android boot image padded to the recovery partition
# (linux/usbinstall/make-recovery.sh). The package is generic: no serial number or recovery checksum of one
# projector in the package; on first use it saves that projector's own recovery onto the stick.
#
# OUTDIR/stick/:
#   txupdate.zip                           signed (the public Rockchip test key the stock recovery trusts);
#                                          update-binary = hy300-stickboot.sh with the values below pinned
#   hy300-linux/u3rec.img                  our kernel + the TXCZ board tree as an Android boot image, padded
#                                          to the `recovery` partition (linux/usbinstall/make-recovery.sh)
#   hy300-linux/reboot-recovery            static arm64: RESTART2 "recovery" (no AOSP init, no misc)
#   SHA256SUMS
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); TOP=$(cd "$HERE/../.." && pwd)
OUT=${1:?usage: make-stickboot.sh OUTDIR RECOVERY_IMG}
IMG=${2:?usage: make-stickboot.sh OUTDIR RECOVERY_IMG}
KEY=${HY300_OTA_KEY:?set HY300_OTA_KEY to testkey.pk8 (README: Signing)}
CERT=${HY300_OTA_CERT:?set HY300_OTA_CERT to testkey.x509.pem (README: Signing)}
S=$OUT/stick; L=$S/hy300-linux
mkdir -p "$L"

IMG_SHA=$(shasum -a 256 "$IMG" | cut -d' ' -f1)
IMG_SIZE=$(wc -c < "$IMG" | tr -d ' ')
[ "$IMG_SIZE" = 113246208 ] || { echo "$IMG is not the recovery partition's size (113246208)"; exit 1; }
[ "$(head -c 8 "$IMG")" = "ANDROID!" ] || { echo "$IMG is not an Android boot image"; exit 1; }
[ "$(dd if="$IMG" bs=1 skip=16 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 00000000 ] || { echo "$IMG has a ramdisk: not one of ours"; exit 1; }

zig cc -target aarch64-linux-musl -static -O2 -s -Wall -Werror -o "$L/reboot-recovery" "$HERE/reboot-recovery.c"
ft=$(file "$L/reboot-recovery")
[[ "$ft" =~ ARM\ aarch64.*statically\ linked ]] || { echo "$ft"; echo "reboot-recovery is not static arm64"; exit 1; }
HELPER_SHA=$(shasum -a 256 "$L/reboot-recovery" | cut -d' ' -f1)
cp "$IMG" "$L/u3rec.img"

W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
sed -e "s/@IMG_SHA@/$IMG_SHA/g" -e "s/@IMG_SIZE@/$IMG_SIZE/g" -e "s/@HELPER_SHA@/$HELPER_SHA/g" \
	-e "s/@IMG_SHA_SHORT@/${IMG_SHA:0:8}/g" \
	"$HERE/hy300-stickboot.sh" > "$W/update-binary"
if /usr/bin/grep -n '@[A-Z_]*@' "$W/update-binary"; then echo "unfilled placeholder"; exit 1; fi
sh -n "$W/update-binary"
cp "$W/update-binary" "$OUT/update-binary"          # the exact script inside the zip, for the desk test
python3 -I "$TOP/scripts/otazip.py" build "$S/txupdate.zip" --binary "$W/update-binary" \
	--metadata ota-type=BLOCK --metadata post-timestamp=0 --key "$KEY" --cert "$CERT" | tail -1
python3 -I "$TOP/scripts/otazip.py" verify "$S/txupdate.zip" --cert "$CERT" | tail -1
cat > "$S/README-STICKBOOT.txt" <<'EOF'
Linux for the HY300 projector (the Rockchip RK3326 version, TXCZ board).

To start Linux: start the projector as usual and wait for Android's home screen. Then plug
this stick in. Android says "System update" and the projector restarts twice. It takes about
two and a half minutes to reach the Linux desktop. If nothing happens within a minute, pull
the stick out and push it back in.

Leave the stick in for at least two minutes after the desktop appears. In that time Linux makes
sure that Android has its own recovery software back, and makes the stick ready for next time.

To get Android back: pull the stick out. The projector restarts into Android by itself.

If the stick decides not to go ahead, it renames txupdate.zip to txupdate-stopped-*.zip, so it
cannot try again in a loop, and writes the reason to hy300-linux/stickboot-last.log. If it is
called txupdate-pending.zip, a start was cut short. In both cases let Android run for ten minutes
without any stick first. Then rename the file to txupdate.zip to try again. (Windows may hide the
.zip: then rename txupdate-pending to txupdate.) If you write the stick again instead, wait the
ten minutes all the same: a freshly written stick is switched on from the start.

If you installed Linux on the projector, hy300-android in a terminal brings Android back.

The programs on this stick are free software under the GPL and other licences. The guide, and
where to get the source code: https://github.com/camdsmith/hy300-usb-linux
The Wi-Fi chip's firmware files (SWT6621S_*, sv6160lite.nvbin) are copyright Seekwave Technology
and come without a stated licence.
EOF
(cd "$S" && find . -type f ! -name SHA256SUMS ! -name '.*' | sort | xargs shasum -a 256 > SHA256SUMS)
cat "$S/SHA256SUMS"
