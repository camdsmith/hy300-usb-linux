#!/usr/bin/env bash
# Build one HY300 kernel variant, the device trees and the FIT. Runs inside the container
# (see linux/build-docker.sh): /src = this repo's linux/ (read-only), /build = work dir.
#
#   VARIANT=v1 (default)  arm64 defconfig + kernel.fragment       -> out/linux-v1
#   VARIANT=mini          tinyconfig + mini.fragment, small enough
#                         for the MaskROM second-stage payload     -> out/linux-mini
#
# Every step that could hand the projector something wrong is a hard stop:
#   - kernel tarball signature must be good and made by the pinned stable key;
#   - every fragment line must survive olddefconfig;
#   - the device tree must pass check_dtb.py against dtb-allowlist.txt;
#   - the kernel must end below 0x08300000 (U-Boot's live tree);
#   - mini: the Image file (initramfs included) must be <= 7,340,032 bytes;
#   - the FIT must end below 0x04000000 (kernel load address);
#   - the FIT's embedded images must hash-match the files we built.
set -euo pipefail

KVER="${KVER:?set KVER, e.g. 6.18.65}"
VARIANT="${VARIANT:-v1}"
MAX_IMAGE=
FRAGMENT2=
FRAGMENT3=
case "$VARIANT" in
v1) BASECONFIG=defconfig; FRAGMENT=kernel.fragment; FIT=linux;;
mini) BASECONFIG=tinyconfig; FRAGMENT=mini.fragment; FIT=linux-mini; MAX_IMAGE=7340032;;
mininet) BASECONFIG=tinyconfig; FRAGMENT=mini.fragment; FRAGMENT2=mininet.fragment; FIT=linux-mininet; MAX_IMAGE=7340032;;
# card: mini + card.fragment. Boots from the SD card; 15 MiB until the boot ROM's own limit
# for a card is measured (6.3 MB is known to load).
card) BASECONFIG=tinyconfig; FRAGMENT=mini.fragment; FRAGMENT2=card.fragment; FIT=linux-card; MAX_IMAGE=15728640;;
# stock: card + stock.fragment. Booted by the vendor U-Boot from `recovery` (RELOCATABLE, hy300.boot=stock).
stock) BASECONFIG=tinyconfig; FRAGMENT=mini.fragment; FRAGMENT2=card.fragment; FRAGMENT3=stock.fragment; FIT=linux-stock; MAX_IMAGE=15728640;;
# desk3: card + desk3.fragment (NBD root, longer cap). Started by kexec from mininet, not the boot ROM.
desk3) BASECONFIG=tinyconfig; FRAGMENT=mini.fragment; FRAGMENT2=card.fragment; FRAGMENT3=desk3.fragment; FIT=linux-desk3; MAX_IMAGE=15728640;;
*) echo "VARIANT must be v1, mini, mininet, card, stock or desk3, not '$VARIANT'"; exit 1;;
esac
# Greg Kroah-Hartman's signing key (stable releases). Checked against the
# signature's VALIDSIG fingerprint, not just "good signature from some key".
STABLE_FPR=647F28654894E3BD457199BE38DBBDC86092693E
SRC=/src
B=/build
OUT=$B/out
K=$B/linux-$KVER
KO=$B/kbuild
X=(ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O="$KO")
# One work dir per variant (build-docker.sh keeps them apart): refuse to mix.
if [ -f "$B/variant" ] && [ "$(cat "$B/variant")" != "$VARIANT" ]; then
	echo "work dir $B belongs to variant $(cat "$B/variant"), not $VARIANT"; exit 1
fi
echo "$VARIANT" > "$B/variant"
mkdir -p "$B/dl" "$OUT" "$B/rootfs"
step() { printf '\n=== %s ===\n' "$*"; }

step "1. kernel $KVER: download and verify the signature"
cd "$B/dl"
[ -f "linux-$KVER.tar.xz" ] || wget -q "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$KVER.tar.xz"
[ -f "linux-$KVER.tar.sign" ] || wget -q "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$KVER.tar.sign"
export GNUPGHOME="$B/gnupg"
mkdir -p -m 700 "$GNUPGHOME"
gpg --batch --auto-key-locate clear,wkd --locate-keys gregkh@kernel.org >/dev/null 2>&1 || true
xz -cd "linux-$KVER.tar.xz" | gpg --batch --status-fd 1 --verify "linux-$KVER.tar.sign" - > "$B/gpg-status.txt" 2>&1 || {
	cat "$B/gpg-status.txt"; echo "KERNEL SIGNATURE CHECK FAILED"; exit 1; }
fpr=$(awk '/VALIDSIG/ {print $3}' "$B/gpg-status.txt")
[ "$fpr" = "$STABLE_FPR" ] || { cat "$B/gpg-status.txt"; echo "SIGNED BY $fpr, NOT THE PINNED STABLE KEY"; exit 1; }
echo "good signature from $fpr; tarball sha256 $(sha256sum "linux-$KVER.tar.xz" | cut -d' ' -f1)"
[ -d "$K" ] || tar -C "$B" -xf "linux-$KVER.tar.xz"

step "1b. source patches (linux/patches/*.py: each edits by anchors that must match once)"
# A changed patch set gets a fresh tree and fresh objects: re-unpacked files keep the
# tarball's old timestamps, so make would otherwise keep objects built from the old patches.
psum=$(cat "$SRC"/patches/*.py 2>/dev/null | sha256sum | cut -d' ' -f1)
if [ -f "$B/patches.sha" ] && [ "$(cat "$B/patches.sha")" != "$psum" ]; then
	echo "patch set changed: fresh source tree and build directory"
	rm -rf "$K" "$KO"
	tar -C "$B" -xf "linux-$KVER.tar.xz"
fi
for p in "$SRC"/patches/*.py; do
	[ -f "$p" ] || continue
	python3 -I "$p" "$K"
done
echo "$psum" > "$B/patches.sha"

step "2. userspace: busybox (Debian busybox-static arm64), helpers, init"
BB=/opt/busybox-arm64/usr/bin/busybox
[ -f "$BB" ] || BB=/opt/busybox-arm64/bin/busybox
[ -f "$BB" ] || { echo "busybox binary not found in the Debian package"; exit 1; }
cp "$BB" "$B/rootfs/busybox"
ft=$(file "$B/rootfs/busybox")
[[ "$ft" =~ ARM\ aarch64.*static(ally|-pie)\ linked ]] || { echo "$ft"; echo "busybox is not static arm64"; exit 1; }
# Capture once: `strings | grep -q` under pipefail fails when grep exits early (SIGPIPE).
strings -n 2 "$B/rootfs/busybox" > "$B/busybox-strings.txt"
for a in sh mount mkdir cat cp ls sha256sum devmem zcat ifconfig ip httpd setsid sleep cut head od basename grep tee dmesg sync watchdog base64 stty seq dd blockdev readlink wc printf; do
	grep -qx "$a" "$B/busybox-strings.txt" || { echo "busybox lacks applet $a"; exit 1; }
done
# The mini (MaskROM RAM) kernel must stay under its payload cap with the TXCZ display path
# in it, so it carries only the helpers its init uses (memdump: the vendor-region copy; rebootto;
# u3lcd). hy300panel is a Q2707 tool. The development-only helpers (wptest, recwrite, cardwrite,
# fbplay) are not in this repository.
HELPERS="memdump rebootto hy300panel u3lcd kexecboot"
# u3lcd: the TXCZ board's panel-controller sequence, needed by the display (mini) kernel only.
case "$VARIANT" in mini) HELPERS="memdump rebootto u3lcd";; mininet) HELPERS="memdump rebootto kexecboot";; esac
for h in $HELPERS; do
	aarch64-linux-gnu-gcc -static -O2 -s -Wall -Werror -o "$B/rootfs/$h" "$SRC/initramfs/$h.c"
	ft=$(file "$B/rootfs/$h")
	[[ "$ft" =~ ARM\ aarch64.*static(ally|-pie)\ linked ]] || { echo "$ft"; echo "$h is not static arm64"; exit 1; }
done
cp "$SRC/initramfs/init" "$B/rootfs/init"
cp "$SRC/initramfs/park-maskrom" "$B/rootfs/park-maskrom"
cp "$SRC/initramfs/cpus-off" "$B/rootfs/cpus-off"
cp "$SRC/initramfs/hy300-udhcpc" "$B/rootfs/hy300-udhcpc"
sh -n "$B/rootfs/init"
sh -n "$B/rootfs/park-maskrom"
sh -n "$B/rootfs/cpus-off"
sh -n "$B/rootfs/hy300-udhcpc"
cat > "$B/initramfs.list" <<EOF
dir /bin 0755 0 0
dir /sbin 0755 0 0
dir /dev 0755 0 0
dir /proc 0755 0 0
dir /sys 0755 0 0
dir /run 0755 0 0
dir /tmp 1777 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/null 0666 0 0 c 1 3
file /bin/busybox $B/rootfs/busybox 0755 0 0
$(for h in $HELPERS; do echo "file /bin/$h $B/rootfs/$h 0755 0 0"; done)
file /bin/park-maskrom $B/rootfs/park-maskrom 0755 0 0
file /bin/cpus-off $B/rootfs/cpus-off 0755 0 0
file /bin/hy300-udhcpc $B/rootfs/hy300-udhcpc 0755 0 0
file /init $B/rootfs/init 0755 0 0
slink /bin/sh busybox 0777 0 0
EOF

step "3. kernel config ($VARIANT): $BASECONFIG + $FRAGMENT ${FRAGMENT2:++ $FRAGMENT2}${FRAGMENT3:+ + $FRAGMENT3}, then verify every line"
# One merged list: FRAGMENT2's lines override FRAGMENT's for the same option (the card
# variant turns NET on, which mini turns off), so the verify step checks the final intent.
python3 -I - "$SRC/$FRAGMENT" ${FRAGMENT2:+"$SRC/$FRAGMENT2"} ${FRAGMENT3:+"$SRC/$FRAGMENT3"} > "$B/fragment.merged" <<'PYEOF'
import sys
order, last = [], {}
for f in sys.argv[1:]:
    for line in open(f):
        w = line.split(None, 2)
        if not w or w[0].startswith("#"):
            continue
        if len(w) < 2:
            sys.exit("bad fragment line in %s: %r" % (f, line))
        if w[1] not in last:
            order.append(w[1])
        last[w[1]] = line.rstrip("\n")
print("\n".join(last[n] for n in order))
PYEOF
make -C "$K" "${X[@]}" "$BASECONFIG" >/dev/null
CFG=(bash "$K/scripts/config" --file "$KO/.config")
while read -r act name val; do
	case "$act" in ''|'#'*) continue;; esac
	case "$act" in
		enable) "${CFG[@]}" --enable "$name";;
		disable) "${CFG[@]}" --disable "$name";;
		set-str) "${CFG[@]}" --set-str "$name" "$val";;
		set-val) "${CFG[@]}" --set-val "$name" "$val";;
		*) echo "bad fragment line: $act $name"; exit 1;;
	esac
done < "$B/fragment.merged"
make -C "$K" "${X[@]}" olddefconfig >/dev/null
fail=0
while read -r act name val; do
	case "$act" in ''|'#'*) continue;; esac
	got=$("${CFG[@]}" --state "$name")
	case "$act" in
		enable) [ "$got" = y ] || { echo "CONFIG_$name wanted y, got $got"; fail=1; };;
		disable) case "$got" in n|undef) ;; *) echo "CONFIG_$name wanted off, got $got"; fail=1;; esac;;
		set-str|set-val) [ "$got" = "$val" ] || { echo "CONFIG_$name wanted $val, got $got"; fail=1; };;
	esac
done < "$B/fragment.merged"
# ROCKCHIP_IODOMAIN sets pin voltages from the tree, and a wrong one can damage the processor. It
# stays off in every kernel but the TXCZ board's (desk3), whose tree gives one entry, copied from
# that board's vendor tree: VCCIO1 at 1.8 V (checked below, after the trees are built).
MUST_OFF="CPUFREQ_DT ARM_PSCI_CPUIDLE REGULATOR_RK808 MFD_RK8XX"
[ "$VARIANT" = desk3 ] || MUST_OFF="$MUST_OFF ROCKCHIP_IODOMAIN"
for must_off in $MUST_OFF; do
	got=$("${CFG[@]}" --state "$must_off")
	case "$got" in n|undef) ;; *) echo "CONFIG_$must_off must be off, got $got"; fail=1;; esac
done
[ "$fail" = 0 ] || { echo "CONFIG CHECK FAILED"; exit 1; }
echo "config verified"

step "4. device trees (v1: no eMMC; v2: eMMC read-only for the backup; v3: v2 + the PMIC bus, nothing on it)"
cp "$SRC"/dts/rk3326-hy300-unit2*.dts "$K/arch/arm64/boot/dts/rockchip/"
# the TXCZ board has its own tree; a Q2707 tree must never run on it
cp "$SRC"/dts/rk3326-hy300-unit3*.dts "$K/arch/arm64/boot/dts/rockchip/" 2>/dev/null || true
for d in rk3326-hy300-unit3 rk3326-hy300-unit3-card rk3326-hy300-unit2 rk3326-hy300-unit2-v2 rk3326-hy300-unit2-v3 rk3326-hy300-unit2-v4 rk3326-hy300-unit2-v5 rk3326-hy300-unit2-v5h rk3326-hy300-unit2-v6 rk3326-hy300-unit2-v6t rk3326-hy300-unit2-v5c rk3326-hy300-unit2-v7 rk3326-hy300-unit2-v8 rk3326-hy300-unit2-v9 rk3326-hy300-unit2-v10 rk3326-hy300-unit2-v11 rk3326-hy300-unit2-v12; do
	[ -f "$SRC/dts/$d.dts" ] || continue
	grep -q "$d.dtb" "$K/arch/arm64/boot/dts/rockchip/Makefile" ||
		echo "dtb-\$(CONFIG_ARCH_ROCKCHIP) += $d.dtb" >> "$K/arch/arm64/boot/dts/rockchip/Makefile"
	make -C "$K" "${X[@]}" "rockchip/$d.dtb"
	cp "$KO/arch/arm64/boot/dts/rockchip/$d.dtb" "$OUT/"
done
python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2.dtb" --print-enabled > "$OUT/enabled-nodes.txt"
if [ -f "$OUT/rk3326-hy300-unit3.dtb" ] && [ -f "$SRC/dtb-allowlist-unit3.txt" ]; then
	python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit3.dtb" --print-enabled > "$OUT/enabled-nodes-unit3.txt"
	python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit3.dtb" "$SRC/dtb-allowlist-unit3.txt" --allowlist-only || { echo "unit 3 tree does not match its allowlist"; exit 1; }
	# Pin voltages: the TXCZ tree may name exactly one pin group, VCCIO1, and no other tree any.
	for t in "$OUT"/rk3326-hy300-*.dtb; do
		sup=$("$KO/scripts/dtc/dtc" -I dtb -O dts "$t" 2>/dev/null | { grep -oE 'vccio[0-9a-z-]*-supply|pmuio[0-9]-supply' || true; } | sort -u | tr '\n' ' ')
		case "$(basename "$t")" in
		rk3326-hy300-unit3.dtb|rk3326-hy300-unit3-card.dtb) want="vccio1-supply ";;
		*) want="";;
		esac
		[ "$sup" = "$want" ] || { echo "$(basename "$t"): pin-voltage entries are '$sup', must be '$want'"; exit 1; }
	done
	echo "pin-voltage entries: OK (VCCIO1 in the TXCZ trees, none elsewhere)"
	if [ -f "$OUT/rk3326-hy300-unit3-card.dtb" ] && [ -f "$SRC/dtb-allowlist-unit3-card.txt" ]; then
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit3-card.dtb" "$SRC/dtb-allowlist-unit3-card.txt" --allowlist-only || { echo "unit 3 card tree does not match its allowlist"; exit 1; }
	fi
fi
python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v2.dtb" --print-enabled > "$OUT/enabled-nodes-v2.txt"
if [ -f "$SRC/dtb-allowlist.txt" ] && [ -f "$SRC/dtb-allowlist-v2.txt" ]; then
	python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2.dtb" "$SRC/dtb-allowlist.txt"
	python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v2.dtb" "$SRC/dtb-allowlist-v2.txt" --stage=v2
	if [ -f "$OUT/rk3326-hy300-unit2-v3.dtb" ]; then
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v3.dtb" --print-enabled > "$OUT/enabled-nodes-v3.txt"
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v3.dtb" "$SRC/dtb-allowlist-v3.txt" --stage=v3
	fi
	if [ -f "$OUT/rk3326-hy300-unit2-v4.dtb" ]; then
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v4.dtb" --print-enabled > "$OUT/enabled-nodes-v4.txt"
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v4.dtb" "$SRC/dtb-allowlist-v4.txt" --stage=v4
	fi
	if [ -f "$OUT/rk3326-hy300-unit2-v5.dtb" ]; then
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v5.dtb" --print-enabled > "$OUT/enabled-nodes-v5.txt"
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v5.dtb" "$SRC/dtb-allowlist-v4.txt" --stage=v5
	fi
	if [ -f "$OUT/rk3326-hy300-unit2-v5h.dtb" ]; then
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v5h.dtb" "$SRC/dtb-allowlist-v4.txt" --stage=v5 --fan-pin-high
	fi
	if [ -f "$OUT/rk3326-hy300-unit2-v6.dtb" ]; then
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v6.dtb" --print-enabled > "$OUT/enabled-nodes-v6.txt"
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v6.dtb" "$SRC/dtb-allowlist-v6.txt" --stage=v6 --fan-pin-high
	fi
	if [ -f "$OUT/rk3326-hy300-unit2-v5c.dtb" ]; then
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v5c.dtb" "$SRC/dtb-allowlist-v4.txt" --stage=v5 --fan-pin-high --sdclk-test
	fi
	if [ -f "$OUT/rk3326-hy300-unit2-v6t.dtb" ]; then
		python3 -I "$SRC/check_dtb.py" "$OUT/rk3326-hy300-unit2-v6t.dtb" "$SRC/dtb-allowlist-v6.txt" --stage=v6 --fan-pin-high
	fi
else
	echo "NO ALLOWLIST YET: review $OUT/enabled-nodes*.txt, commit them as linux/dtb-allowlist*.txt"
	ALLOWLIST_MISSING=1
fi

step "5. kernel Image (with the initramfs built in)"
make -C "$K" "${X[@]}" -j"$(nproc)" Image
cp "$KO/arch/arm64/boot/Image" "$OUT/Image"
# With module support (card variant: the out-of-tree Wi-Fi driver), build the in-tree
# modules too: that writes Module.symvers, which an out-of-tree build needs.
if grep -q "^CONFIG_MODULES=y" "$KO/.config"; then
	make -C "$K" "${X[@]}" -j"$(nproc)" modules
	rm -rf "$OUT/modroot"
	make -C "$K" "${X[@]}" INSTALL_MOD_PATH="$OUT/modroot" modules_install >/dev/null
	echo "modules: $(find "$OUT/modroot" -name '*.ko' | wc -l) in-tree"
fi
python3 -I - "$OUT/Image" <<'EOF'
import struct, sys
h = open(sys.argv[1], "rb").read(64)
assert h[56:60] == b"ARM\x64", "not an arm64 Image"
text_offset, image_size, flags = struct.unpack_from("<QQQ", h, 8)
end = 0x04000000 + text_offset + image_size
print("Image: text_offset 0x%x image_size %d (%.1f MiB) flags 0x%x; ends at 0x%x" % (text_offset, image_size, image_size / 2**20, flags, end))
assert flags & 8, "Image flags bit 3 (placeable anywhere) not set"
assert end < 0x08300000, "KERNEL WOULD OVERLAP U-BOOT'S LIVE TREE AT 0x08300000"
EOF
if [ -n "$MAX_IMAGE" ]; then
	isz=$(stat -c %s "$OUT/Image")
	printf 'Image file %d bytes (%.3f MiB), built-in initramfs %d bytes compressed; limit %d bytes\n' \
		"$isz" "$(echo "$isz / 1048576" | bc -l)" "$(stat -c %s "$KO/usr/initramfs_inc_data")" "$MAX_IMAGE"
	[ "$isz" -le "$MAX_IMAGE" ] || { echo "IMAGE TOO BIG FOR THE MASKROM PAYLOAD: $isz > $MAX_IMAGE bytes"; exit 1; }
	# The config, and the symbol map: this kernel has no KALLSYMS, so an oops in
	# dmesg shows bare addresses that only System.map can name.
	cp "$KO/.config" "$OUT/kernel.config"
	cp "$KO/System.map" "$OUT/System.map"
fi

step "6. FITs"
cp "$SRC/its/linux.its" "$OUT/"
sed -e 's/rk3326-hy300-unit2.dtb/rk3326-hy300-unit2-v2.dtb/' -e 's/description = "rk3326-hy300-unit2";/description = "rk3326-hy300-unit2-v2";/' "$SRC/its/linux.its" > "$OUT/linux-v2.its"
for v in v1 v2; do
	its=linux.its; dtb=rk3326-hy300-unit2.dtb
	[ "$v" = v2 ] && { its=linux-v2.its; dtb=rk3326-hy300-unit2-v2.dtb; }
	(cd "$OUT" && mkimage -f "$its" "$FIT-$v.itb" >/dev/null)
	size=$(stat -c %s "$OUT/$FIT-$v.itb")
	printf 'FIT %s %d bytes; ends at 0x%x (must be < 0x04000000)\n' "$v" "$size" $((0x800800 + size))
	[ $((0x800800 + size)) -lt $((0x04000000)) ] || { echo "FIT $v WOULD OVERLAP THE KERNEL LOAD ADDRESS"; exit 1; }
	mkimage -l "$OUT/$FIT-$v.itb" > "$OUT/fit-listing-$v.txt"
	for pair in kernel:Image "fdt:$dtb"; do
		node=${pair%%:*}; file=${pair#*:}
		dumpimage -T flat_dt -p "$([ "$node" = kernel ] && echo 0 || echo 1)" -o "$B/extracted-$node" "$OUT/$FIT-$v.itb" >/dev/null
		cmp "$B/extracted-$node" "$OUT/$file" || { echo "FIT $v $node does not match $file"; exit 1; }
	done
	nh=$(grep -c "Hash algo: *sha256" "$OUT/fit-listing-$v.txt" || true)
	[ "$nh" = 2 ] || { cat "$OUT/fit-listing-$v.txt"; echo "FIT $v lacks two sha256 hashes (found $nh)"; exit 1; }
	echo "FIT $v verified: both images extract byte-identical, two sha256 hashes"
done

step "7. manifest"
(cd "$OUT" && sha256sum Image rk3326-hy300-unit2.dtb rk3326-hy300-unit2-v2.dtb $(ls rk3326-hy300-unit2-v3.dtb rk3326-hy300-unit2-v4.dtb rk3326-hy300-unit2-v5.dtb rk3326-hy300-unit2-v5h.dtb rk3326-hy300-unit2-v6.dtb rk3326-hy300-unit2-v6t.dtb rk3326-hy300-unit2-v5c.dtb 2>/dev/null) "$FIT-v1.itb" "$FIT-v2.itb" \
	$([[ $VARIANT == mini* ]] && echo kernel.config System.map) > SHA256SUMS && cat SHA256SUMS)
echo "kernel $KVER signer $fpr$([[ $VARIANT == mini* ]] && echo " variant $VARIANT")" > "$OUT/BUILDINFO"
[ "${ALLOWLIST_MISSING:-0}" = 0 ] || { echo "BUILD INCOMPLETE: device-tree allowlist missing"; exit 2; }
echo "BUILD OK"
