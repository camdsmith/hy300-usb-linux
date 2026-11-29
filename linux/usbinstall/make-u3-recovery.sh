#!/usr/bin/env bash
# The `recovery` partition image (our kernel + the TXCZ board's tree) that the stick package writes.
#
#   linux/usbinstall/make-u3-recovery.sh KERNEL_IMAGE DTB default|FIRST32MIB_DUMP OUT.img
#
#   KERNEL_IMAGE      the desk3 Image (RELOCATABLE; the same build that runs in RAM by kexec)
#   DTB               the TXCZ board's tree (out/linux-desk3/rk3326-hy300-unit3.dtb), raw in `second`
#   default           the TXCZ firmware's own `boot` header values (kernel 0x10008000, ramdisk 0x11000000,
#                     second 0x10f00000, tags 0x10000100, os_version 0x18000167), read from a projector
#   FIRST32MIB_DUMP   or a dump of a projector's first 32 MiB: its `boot` header at LBA 51200
#   OUT.img           exactly 113,246,208 bytes = unit 3's `recovery` partition (LBA 133120..354303),
#                     zero-padded to the partition's exact size
#
# Header v0, page 2048, no recovery_dtbo: U-Boot then applies no overlay and hands Linux the tree
# in `second` (from reading the vendor U-Boot), when the start is a BCB or
# 0x5242C303 recovery. A power-button recovery would hand it Android's tree: not used.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); TOP=$(cd "$HERE/../.." && pwd)
K=$1; DTB=$2; V32=$3; OUT=$4
PART=113246208
[ "$(head -c 4 "$DTB" | xxd -p)" = d00dfeed ] || { echo "$DTB is not a device tree blob"; exit 1; }
[ "$(dd if="$K" bs=1 skip=56 count=4 2>/dev/null)" = "ARMd" ] || { echo "$K is not an arm64 Image"; exit 1; }
fdtget "$DTB" / compatible | grep -qw "hy300,txcz-unit3" || { echo "$DTB is not unit 3's tree"; exit 1; }
[ "$(fdtget -t x "$DTB" /syscon@ff010000/reboot-mode mode-recovery)" = 5242c303 ] || { echo "$DTB: no mode-recovery 0x5242c303"; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/img"
cp "$K" "$W/img/kernel"; cp "$DTB" "$W/img/second"
: > "$W/img/ramdisk"
python3 - "$V32" "$W/img/header.json" <<'EOF'
import json, struct, sys
if sys.argv[1] == "default":       # the TXCZ firmware (rk3326_sgo, Android 12) boot header values
    ka, ra, sa, ta, osv = 0x10008000, 0x11000000, 0x10f00000, 0x10000100, 0x18000167
else:
    b = open(sys.argv[1], "rb").read()[51200 * 512: 51200 * 512 + 2048]      # the projector's own boot header
    assert b[:8] == b"ANDROID!", "no boot image at LBA 51200 of the given dump"
    ks, ka, rs, ra, ss, sa, ta, ps, ver, osv = struct.unpack_from("<10I", b, 8)
json.dump({"kernel_addr": ka, "ramdisk_addr": ra, "second_addr": sa, "tags_addr": ta, "page_size": 2048,
           "header_version": 0, "os_version": osv, "name": "hy300-u3-linux",
           "cmdline": "", "extra_cmdline": "",
           "kernel_size": 1, "ramdisk_size": 0, "second_size": 1}, open(sys.argv[2], "w"), indent=1)
EOF
python3 "$TOP/scripts/androidimg.py" pack "$W/img" "$W/rec.img"
python3 "$TOP/scripts/androidimg.py" unpack "$W/rec.img" "$W/check" > /dev/null
cmp "$W/check/kernel" "$K" && cmp "$W/check/second" "$DTB" || { echo "image round trip failed"; exit 1; }
n=$(stat -f %z "$W/rec.img" 2>/dev/null || stat -c %s "$W/rec.img")
[ "$n" -le "$PART" ] || { echo "image $n bytes > partition $PART"; exit 1; }
cp "$W/rec.img" "$OUT"
dd if=/dev/zero bs=1 count=0 seek="$PART" of="$OUT" 2>/dev/null   # extend with zeros to the partition size
[ "$(stat -f %z "$OUT" 2>/dev/null || stat -c %s "$OUT")" = "$PART" ] || { echo "padding failed"; exit 1; }
echo "$(shasum -a 256 "$OUT" | cut -d' ' -f1)  $(basename "$OUT")  (image $n bytes, padded to $PART)"
echo "kernel $(shasum -a 256 "$K" | cut -d' ' -f1)  dtb $(shasum -a 256 "$DTB" | cut -d' ' -f1)"
