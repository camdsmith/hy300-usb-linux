#!/usr/bin/env bash
# Build one flashable USB-stick image (write it with Raspberry Pi Imager, balenaEtcher or write-stick.sh).
#
#   scripts/make-stick-image.sh STICK_DIR ROOT_EXT4 OUT.img
#
#   STICK_DIR  the folder from linux/usbinstall/make-stickboot.sh (txupdate.zip, hy300-linux/, README)
#   ROOT_EXT4  the Linux root filesystem (ext4, label HY300LINUX) from linux/rootfs/build-rootfs.sh
#
# Layout (MBR, so Android, its stock recovery and Linux all read it):
#   p1  LBA 2048, 1 GiB, FAT32 "HY300STICK": the package, plus room for each projector's saved recovery
#       (113 MB each; the package saves it there on first use)
#   p2  right after, type 0x83: ROOT_EXT4 as it is (Linux finds it by its label HY300LINUX)
# Needs python3, mtools (mcopy, mmd, mdir) and dosfstools (mkfs.fat); build-all.sh runs it inside the
# build container, which has them.
set -euo pipefail
STICK=${1:?usage: make-stick-image.sh STICK_DIR ROOT_EXT4 OUT.img}
ROOT=${2:?usage: make-stick-image.sh STICK_DIR ROOT_EXT4 OUT.img}
OUT=${3:?usage: make-stick-image.sh STICK_DIR ROOT_EXT4 OUT.img}
for t in python3 mcopy mmd mdir mkfs.fat truncate; do command -v "$t" >/dev/null || { echo "needs $t (mtools, dosfstools)"; exit 1; }; done
[ -f "$STICK/txupdate.zip" ] && [ -f "$STICK/hy300-linux/linux-recovery.img" ] && [ -f "$STICK/hy300-linux/reboot-recovery" ] ||
	{ echo "$STICK is not a make-stickboot.sh output (txupdate.zip, hy300-linux/linux-recovery.img, hy300-linux/reboot-recovery)"; exit 1; }
size() { wc -c < "$1" | tr -d " "; }
[ "$(dd if="$ROOT" bs=1 skip=1080 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 53ef ] || { echo "$ROOT: no ext4 superblock"; exit 1; }
[ "$(dd if="$ROOT" bs=1 skip=1144 count=10 2>/dev/null)" = HY300LINUX ] || { echo "$ROOT: label is not HY300LINUX"; exit 1; }
RS=$(size "$ROOT"); [ $((RS % 512)) = 0 ] || { echo "$ROOT: size not in whole sectors"; exit 1; }
P1=2048; P1N=2097152                        # 1 GiB
P2=$((P1 + P1N)); P2N=$(( (RS / 512 + 2047) / 2048 * 2048 ))
TOTAL=$((P2 + P2N))
# The image gets its name when it is complete: if the disk fills up half way, nothing may be left that looks like one.
FINAL=$OUT; OUT=$OUT.part
W=$(mktemp -d); trap 'rm -rf "$W" "$OUT"' EXIT

# p1: FAT32 with the package files (no macOS indexing: .metadata_never_index)
truncate -s $((P1N * 512)) "$W/p1.img"
mkfs.fat -F 32 -n HY300STICK "$W/p1.img" >/dev/null
export MTOOLS_SKIP_CHECK=1
mmd -i "$W/p1.img" ::/hy300-linux
mcopy -i "$W/p1.img" "$STICK/txupdate.zip" ::/txupdate.zip
for f in "$STICK"/hy300-linux/*; do mcopy -i "$W/p1.img" "$f" "::/hy300-linux/$(basename "$f")"; done
for f in "$STICK"/*.txt; do [ -f "$f" ] && mcopy -i "$W/p1.img" "$f" "::/$(basename "$f")"; done
: > "$W/never"; mcopy -i "$W/p1.img" "$W/never" ::/.metadata_never_index

# the image: zeros, MBR, p1, p2
rm -f "$FINAL" "$OUT"; truncate -s $((TOTAL * 512)) "$OUT"
python3 - "$OUT" "$P1" "$P1N" "$P2" "$P2N" <<'EOF'
import os, struct, sys
out, p1, p1n, p2, p2n = sys.argv[1], *map(int, sys.argv[2:])
mbr = bytearray(512)
mbr[440:444] = os.urandom(4)
ent = lambda t, start, n: struct.pack("<B3sB3sII", 0, b"\xfe\xff\xff", t, b"\xfe\xff\xff", start, n)
mbr[446:462] = ent(0x0C, p1, p1n)
mbr[462:478] = ent(0x83, p2, p2n)
mbr[510:512] = b"\x55\xaa"
with open(out, "r+b") as f:
    f.write(mbr)
EOF
dd if="$W/p1.img" of="$OUT" bs=1M seek=$((P1 / 2048)) conv=notrunc status=none
dd if="$ROOT" of="$OUT" bs=1M seek=$((P2 / 2048)) conv=notrunc status=none
# check: the package and the root are where the table says
mdir -i "$OUT@@$((P1 * 512))" ::/hy300-linux >/dev/null || { echo "p1 not readable in the image"; exit 1; }
[ "$(dd if="$OUT" bs=512 skip=$P2 count=4 2>/dev/null | dd bs=1 skip=1144 count=10 2>/dev/null)" = HY300LINUX ] || { echo "root not at p2"; exit 1; }
mv "$OUT" "$FINAL"
echo "wrote $FINAL: $(( TOTAL * 512 )) bytes; p1 FAT32 HY300STICK 1 GiB at LBA $P1, p2 root at LBA $P2 ($RS bytes)"
