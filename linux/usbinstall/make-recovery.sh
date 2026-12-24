#!/usr/bin/env bash
# Make the image that the stick package writes into the projector's `recovery` partition: our kernel and the TXCZ
# board's device tree in an Android boot image, because that is what the projector's bootloader (U-Boot) can start.
#
#   linux/usbinstall/make-recovery.sh KERNEL_IMAGE DTB OUT.img
#
#   KERNEL_IMAGE   out/kernel/Image
#   DTB            out/kernel/rk3326-hy300-txcz.dtb
#   OUT.img        filled up with zeros to the exact size of the partition: 113,246,208 bytes (sectors 133120 to 354303)
#
# The header is version 0 with 2048-byte pages and no recovery_dtbo, and the device tree is its `second` part, as it is.
# With that, the projector's U-Boot puts no overlay on the tree and hands it to Linux, if the boot message in `misc` or
# the boot-mode register (0x5242C303) asked for `recovery`. For a recovery that was asked for with the power button it
# takes Android's own tree instead, so this project never starts that way.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); TOP=$(cd "$HERE/../.." && pwd)
[ $# = 3 ] || { echo "usage: make-recovery.sh KERNEL_IMAGE DTB OUT.img"; exit 1; }
K=$1; DTB=$2; OUT=$3
PART=113246208
[ "$(head -c 4 "$DTB" | xxd -p)" = d00dfeed ] || { echo "$DTB is not a device tree blob"; exit 1; }
[ "$(dd if="$K" bs=1 skip=56 count=4 2>/dev/null)" = "ARMd" ] || { echo "$K is not an arm64 Image"; exit 1; }
fdtget "$DTB" / compatible | grep -qE '(^| )hy300,txcz( |$)' || { echo "$DTB is not the TXCZ board's tree"; exit 1; }
[ "$(fdtget -t x "$DTB" /syscon@ff010000/reboot-mode mode-recovery)" = 5242c303 ] || { echo "$DTB: no mode-recovery 0x5242c303"; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/img"
cp "$K" "$W/img/kernel"; cp "$DTB" "$W/img/second"
: > "$W/img/ramdisk"
python3 - "$W/img/header.json" <<'EOF'
import json, sys
# The addresses and the version are those in the `boot` image of the projector's own Android (rk3326_sgo, Android 12).
# A size of 1 only says that the part is there: androidimg.py takes the real size from the file.
json.dump({"kernel_addr": 0x10008000, "ramdisk_addr": 0x11000000, "second_addr": 0x10f00000, "tags_addr": 0x10000100,
           "page_size": 2048, "header_version": 0, "os_version": 0x18000167, "name": "hy300-linux",
           "cmdline": "", "extra_cmdline": "",
           "kernel_size": 1, "ramdisk_size": 0, "second_size": 1}, open(sys.argv[1], "w"), indent=1)
EOF
python3 "$TOP/scripts/androidimg.py" pack "$W/img" "$W/rec.img"
python3 "$TOP/scripts/androidimg.py" unpack "$W/rec.img" "$W/check" > /dev/null
cmp "$W/check/kernel" "$K" && cmp "$W/check/second" "$DTB" || { echo "image round trip failed"; exit 1; }
n=$(wc -c < "$W/rec.img" | tr -d ' ')
[ "$n" -le "$PART" ] || { echo "image $n bytes > partition $PART"; exit 1; }
cp "$W/rec.img" "$OUT"
dd if=/dev/zero bs=1 count=0 seek="$PART" of="$OUT" 2>/dev/null   # extend with zeros to the partition size
[ "$(wc -c < "$OUT" | tr -d ' ')" = "$PART" ] || { echo "padding failed"; exit 1; }
echo "$(shasum -a 256 "$OUT" | cut -d' ' -f1)  $(basename "$OUT")  (image $n bytes, padded to $PART)"
echo "kernel $(shasum -a 256 "$K" | cut -d' ' -f1)  dtb $(shasum -a 256 "$DTB" | cut -d' ' -f1)"
