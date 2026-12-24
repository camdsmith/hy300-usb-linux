#!/usr/bin/env bash
# Build the kernel, its built-in startup system and the TXCZ board's device tree. Runs inside the
# build container (linux/build-docker.sh starts it): /src = this repository's linux/, /build = the
# work folder. The result is in /build/out: Image, the device tree, kernel.config, System.map and
# SHA256SUMS.
#
# Every step that could hand the projector something wrong stops the build:
#   - the kernel source must carry a good signature from the pinned stable-kernel key;
#   - every line of kernel.fragment must be in the finished configuration;
#   - the device tree must switch on exactly the devices listed in dtb-allowlist.txt, and give a
#     voltage to one group of pins only (check_pinvolt.py);
#   - the kernel must fit the space the bootloader leaves for it.
set -euo pipefail

KVER="${KVER:?set KVER, e.g. 6.18.65}"
DTB=rk3326-hy300-txcz.dtb
MAX_IMAGE=15728640
# Greg Kroah-Hartman's signing key (stable releases). Compared with the fingerprint in the
# signature itself, so "a good signature from some key" is not enough.
STABLE_FPR=647F28654894E3BD457199BE38DBBDC86092693E
SRC=/src
B=/build
OUT=$B/out
K=$B/linux-$KVER
KO=$B/kbuild
X=(ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O="$KO")
mkdir -p "$B/dl" "$OUT" "$B/rootfs"
step() { printf '\n=== %s ===\n' "$*"; }

step "1. kernel $KVER: download, check the signature, apply linux/patches"
cd "$B/dl"
for f in "linux-$KVER.tar.xz" "linux-$KVER.tar.sign"; do     # a cut-off download must not look finished
	[ -f "$f" ] || { wget -q -O "$f.part" "https://cdn.kernel.org/pub/linux/kernel/v6.x/$f" && mv "$f.part" "$f"; } || { echo "download failed: $f"; exit 1; }
done
export GNUPGHOME="$B/gnupg"
mkdir -p -m 700 "$GNUPGHOME"
gpg --batch --auto-key-locate clear,wkd --locate-keys gregkh@kernel.org >/dev/null 2>&1 || true
xz -cd "linux-$KVER.tar.xz" | gpg --batch --status-fd 1 --verify "linux-$KVER.tar.sign" - > "$B/gpg-status.txt" 2>&1 || {
	cat "$B/gpg-status.txt"; echo "KERNEL SIGNATURE CHECK FAILED"; exit 1; }
fpr=$(awk '/VALIDSIG/ {print $3}' "$B/gpg-status.txt")
[ "$fpr" = "$STABLE_FPR" ] || { cat "$B/gpg-status.txt"; echo "SIGNED BY $fpr, NOT THE PINNED STABLE KEY"; exit 1; }
echo "good signature from $fpr; tarball sha256 $(sha256sum "linux-$KVER.tar.xz" | cut -d' ' -f1)"
# A changed patch or kernel version, or an unpacking that was cut short, gets a fresh source tree and
# fresh objects: unpacked files keep the tarball's old dates, so make would otherwise keep objects
# built from the old ones. Only one tree is ever there, because the driver builds look for it.
psum="$KVER $(cat "$SRC"/patches/*.py | sha256sum | cut -d' ' -f1)"
if [ ! -d "$K" ] || [ "$(cat "$B/patches.sha" 2>/dev/null)" != "$psum" ]; then
	rm -rf "$B/patches.sha" "$B"/linux-*/ "$KO"
	tar -C "$B" -xf "$B/dl/linux-$KVER.tar.xz"
fi
for p in "$SRC"/patches/*.py; do                      # each edits by anchors that must match once
	python3 -I "$p" "$K"
done
echo "$psum" > "$B/patches.sha"

step "2. the startup system: BusyBox (Debian's static arm64 build), small helpers, init"
BB=/opt/busybox-arm64/usr/bin/busybox
[ -f "$BB" ] || BB=/opt/busybox-arm64/bin/busybox
[ -f "$BB" ] || { echo "busybox binary not found in the Debian package"; exit 1; }
cp "$BB" "$B/rootfs/busybox"
ft=$(file "$B/rootfs/busybox")
[[ "$ft" =~ ARM\ aarch64.*static(ally|-pie)\ linked ]] || { echo "$ft"; echo "busybox is not static arm64"; exit 1; }
strings -n 2 "$B/rootfs/busybox" > "$B/busybox-strings.txt"
grep -m 1 '^BusyBox v' "$B/busybox-strings.txt" > "$OUT/busybox-version.txt"      # for BUILD-INFO.txt
# Every command the startup scripts use has to be in it. Its own list is the proof; where it cannot run (an x86-64
# computer without QEMU's arm64 handler), a look at the texts in the file is better than nothing.
"$BB" --list > "$B/busybox-applets.txt" 2>/dev/null && [ -s "$B/busybox-applets.txt" ] || cp "$B/busybox-strings.txt" "$B/busybox-applets.txt"
for a in sh mount umount mkdir cat cp mv ln rm ls sha256sum devmem zcat ifconfig ip httpd setsid sleep cut head tail od basename grep sed tr tee dmesg sync watchdog base64 stty seq dd blockdev readlink wc printf findfs losetup pidof chroot; do
	grep -qx -- "$a" "$B/busybox-applets.txt" || { echo "busybox lacks the command $a"; exit 1; }
done
HELPERS="memdump rebootto hy300panel u3lcd kexecboot"
for h in $HELPERS; do
	aarch64-linux-gnu-gcc -static -O2 -s -Wall -Werror -o "$B/rootfs/$h" "$SRC/initramfs/$h.c"
	ft=$(file "$B/rootfs/$h")
	[[ "$ft" =~ ARM\ aarch64.*static(ally|-pie)\ linked ]] || { echo "$ft"; echo "$h is not static arm64"; exit 1; }
done
for s in init park-maskrom cpus-off hy300-udhcpc hy300-give-back; do
	cp "$SRC/initramfs/$s" "$B/rootfs/$s"
	sh -n "$B/rootfs/$s"
done
cat > "$B/initramfs.list" <<EOT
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
file /bin/hy300-give-back $B/rootfs/hy300-give-back 0755 0 0
file /init $B/rootfs/init 0755 0 0
slink /bin/sh busybox 0777 0 0
EOT

step "3. kernel options: tinyconfig + kernel.fragment, then read every line back"
make -C "$K" "${X[@]}" tinyconfig >/dev/null
CFG=(bash "$K/scripts/config" --file "$KO/.config")
while read -r act name val; do
	case "$act" in
		''|'#'*) ;;
		enable) "${CFG[@]}" --enable "$name";;
		disable) "${CFG[@]}" --disable "$name";;
		set-str) "${CFG[@]}" --set-str "$name" "$val";;
		set-val) "${CFG[@]}" --set-val "$name" "$val";;
		*) echo "bad line in kernel.fragment: $act $name"; exit 1;;
	esac
done < "$SRC/kernel.fragment"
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
done < "$SRC/kernel.fragment"
# These could change a voltage or a speed, so they are checked again by name.
for must_off in CPUFREQ_DT ARM_PSCI_CPUIDLE REGULATOR_RK808 MFD_RK8XX; do
	got=$("${CFG[@]}" --state "$must_off")
	case "$got" in n|undef) ;; *) echo "CONFIG_$must_off must be off, got $got"; fail=1;; esac
done
[ "$fail" = 0 ] || { echo "CONFIG CHECK FAILED"; exit 1; }
echo "options verified"

step "4. the device tree"
D=$K/arch/arm64/boot/dts/rockchip
cp "$SRC/dts/${DTB%.dtb}.dts" "$D/"
grep -q "$DTB" "$D/Makefile" || echo "dtb-\$(CONFIG_ARCH_ROCKCHIP) += $DTB" >> "$D/Makefile"
make -C "$K" "${X[@]}" "rockchip/$DTB"
cp "$KO/arch/arm64/boot/dts/rockchip/$DTB" "$OUT/"
python3 -I "$SRC/check_dtb.py" "$OUT/$DTB" "$SRC/dtb-allowlist.txt" || { echo "the device tree does not match dtb-allowlist.txt"; exit 1; }
python3 -I "$SRC/check_pinvolt.py" "$OUT/$DTB" vccio1 || exit 1
echo "pin voltages: OK (VCCIO1 at 1.8 V, nothing else given one)"

step "5. the kernel, with the startup system built in, and its modules"
make -C "$K" "${X[@]}" -j"$(nproc)" Image
cp "$KO/arch/arm64/boot/Image" "$OUT/Image"
# the modules step also writes Module.symvers, which the Wi-Fi and HDMI drivers' builds need
make -C "$K" "${X[@]}" -j"$(nproc)" modules
rm -rf "$OUT/modroot"
make -C "$K" "${X[@]}" INSTALL_MOD_PATH="$OUT/modroot" modules_install >/dev/null
echo "modules: $(find "$OUT/modroot" -name '*.ko' | wc -l) in-tree"
python3 -I - "$OUT/Image" "$MAX_IMAGE" <<'EOT'
import os, struct, sys
h = open(sys.argv[1], "rb").read(64)
assert h[56:60] == b"ARM\x64", "not an arm64 Image"
text_offset, image_size, flags = struct.unpack_from("<QQQ", h, 8)
size = os.path.getsize(sys.argv[1])
print("Image: %d bytes, %d in memory" % (size, image_size))
assert flags & 8, "Image flags bit 3 (can be placed anywhere) not set"
# The bootloader loads the kernel at 0x00280000 and keeps its own device tree at 0x08300000. The
# check assumes a load address of 0x04000000, so there is plenty to spare.
assert 0x04000000 + text_offset + image_size < 0x08300000, "the kernel would reach the bootloader's device tree"
assert size <= int(sys.argv[2]), "the kernel is larger than %s bytes" % sys.argv[2]
EOT
# this kernel has no symbol names built in: a crash message shows bare addresses, and System.map
# is what gives them names
cp "$KO/.config" "$OUT/kernel.config"
cp "$KO/System.map" "$OUT/System.map"

step "6. checksums"
(cd "$OUT" && sha256sum Image "$DTB" kernel.config System.map > SHA256SUMS && cat SHA256SUMS)
echo "BUILD OK"
