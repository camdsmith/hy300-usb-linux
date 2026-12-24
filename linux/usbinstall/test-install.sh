#!/bin/bash
# Desk test of hy300-install and hy300-android (linux/rootfs/overlay/usr/local/sbin) on small loop
# devices. No projector. Run it in a privileged Linux container, from the repo root:
#   docker run --rm --privileged -v "$PWD/linux:/src:ro" debian:trixie bash /src/usbinstall/test-install.sh
# The scripts run as they are, except that the parts of the projector they look up (partitions, serial
# number, board, what / is) are answered by stand-ins, and "/" is a small folder. CUT=WORD makes the
# power go just before the first command that contains WORD.
set -u
command -v mkfs.ext4 >/dev/null && command -v mkfs.vfat >/dev/null || { apt-get -qq update && apt-get -qq install -y e2fsprogs dosfstools >/dev/null 2>&1; }
S=/src/rootfs/overlay/usr/local/sbin
T=/t; mkdir -p $T/bin $T/dt $T/tree/etc $T/tree/bin $T/fat; pass=0; fail=0
ok() { if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1)); else echo "  FAIL $1"; fail=$((fail + 1)); fi; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
printf 'AB12cd34\0' > $T/dt/serial-number; printf 'hy300,txcz-unit3\0rockchip,rk3326\0' > $T/dt/compatible
head -c 3000000 /dev/urandom > $T/tree/bin/system; echo HY300INT > $T/init
{ printf 'ANDROID!stock'; head -c 4194291 /dev/urandom; } > $T/stock.img
{ printf 'ANDROID!linux'; head -c 4194291 /dev/urandom; } > $T/linux.img
dev() { truncate -s "$2" "$T/$1.img0"; losetup -f --show "$T/$1.img0"; }
MISC=$(dev misc 1M); REC=$(dev rec 4M); UD=$(dev ud 600M); FAT=$(dev fat 64M)
trap 'umount $T/fat /run/hy300-install-fat /run/hy300-install-target 2>/dev/null; losetup -D' EXIT
mkfs.vfat $FAT >/dev/null; mount $FAT $T/fat; mkdir $T/fat/hy300-linux
N=stock-recovery-AB12cd34.img
cp $T/linux.img $T/fat/hy300-linux/u3rec.img; cp $T/stock.img $T/fat/hy300-linux/$N
(cd $T/fat/hy300-linux && sha256sum $N > $N.sha256)
head -c 4194304 /dev/urandom > $T/fat/hy300-linux/stock-recovery-AA00other.img      # another projector's
(cd $T/fat/hy300-linux && sha256sum stock-recovery-AA00other.img > stock-recovery-AA00other.img.sha256); umount $T/fat

# prepare SCRIPT ROOT-DEVICE: the script with the look-ups replaced
prepare() {
	sed -e "s#/proc/device-tree#$T/dt#g" -e "s#/proc/1/root/init#$T/init#" -e "s#ROOT=\$(findmnt[^)]*)#ROOT=$2#;s#^root=\$(findmnt[^)]*)#root=$2#" \
		-e 's#^UD=$(part userdata 2>/dev/null) || UD=""#UD=$(part userdata)#' -e 's#^DISK=${UD%p\*}#DISK=$MISC#' \
		-e "s#\"\${ROOT%\[0-9\]\*}1\"#$FAT#;s#\"\${root%\[0-9\]\*}1\"#$FAT#" -e "s#^need=.*#need=4000#" -e "s#cp -ax / #cp -a $T/tree/. #" \
		-e "s#/var/lib/hy300/\\\$N#$T/none/\$N#;s#/mnt/stick#$T/none#" -e 's#^echo [sub] > /proc/sysrq-trigger.*##' -e 's#^sleep 3##' \
		"$S/$1" | awk -v m="$MISC" -v r="$REC" -v u="$UD" '/^part\(\) *\{/{print "part() { case $1 in misc) echo " m ";; recovery) echo " r ";; userdata) echo " u ";; esac; }"; skip=1} !skip{print} skip&&/^}/{skip=0}' > "$T/$1"
	[ -z "${CUT:-}" ] || { n=$(grep -nF -- "$CUT" "$T/$1" | sed -n 1p | cut -d: -f1); [ -n "$n" ] || { echo "no line with $CUT"; exit 1; }; sed -i "${n}i kill -9 \$\$" "$T/$1"; }
	sh -n "$T/$1" || exit 1
}
fresh() { dd if=/dev/zero of=$MISC bs=1M count=1 2>/dev/null; dd if=$T/linux.img of=$REC bs=1M 2>/dev/null; mkfs.ext4 -q -F -L android $UD; sync; umount /run/hy300-* 2>/dev/null; rm -rf /run/hy300-*; }
run() { prepare "$1" /dev/sda2; sh "$T/$1" --yes > $T/out 2>&1; RC=$?; sync; echo 3 > /proc/sys/vm/drop_caches; umount /run/hy300-install-target /run/hy300-install-fat /run/hy300-stickfat 2>/dev/null; blockdev --setrw $MISC $REC $UD; }
cmd() { dd if=$MISC bs=32 count=1 2>/dev/null | tr -d '\0'; }
label() { blkid -p -o value -s LABEL $UD; }
rec() { cmp -s $REC "$T/$1.img"; }

echo "A. install"
fresh; run hy300-install
ok "exit 0" '[ $RC = 0 ]'
ok "the system and the saved Android recovery are on it" 'mount -o ro $UD $T/fat && cmp -s $T/tree/bin/system $T/fat/bin/system && cmp -s $T/stock.img $T/fat/var/lib/hy300/$N; r=$?; umount $T/fat; [ $r = 0 ]'
ok "every start is Linux now; recovery untouched" '[ "$(cmd)" = boot-recovery ] && rec linux'
echo "B. install, and the power goes"
fresh; CUT='mke2fs -q' run hy300-install; unset CUT
ok "before anything is erased: Android's data is still there (Linux clears the message at the next start)" '[ "$(label)" = android ] && [ "$(cmd)" = boot-recovery ]'
fresh; CUT='cp -a ' run hy300-install; unset CUT
ok "before the copy: the next start is this Linux, which uses the stick" '[ "$(label)" = HY300INT ] && [ "$(cmd)" = boot-recovery ] && rec linux'
run hy300-install
ok "running it again finishes the job" '[ $RC = 0 ]'

echo "C. back to Android"
run hy300-android
ok "exit 0, this projector's own recovery is back, not the other one's" '[ $RC = 0 ] && rec stock'
ok "with the order to reset the data" 'dd if=$MISC bs=2048 count=1 2>/dev/null | tr "\0" " " | grep -q -- "boot-recovery.*recovery" && dd if=$MISC bs=2048 count=1 2>/dev/null | grep -aq -- "^--wipe_data"'
echo "D. back to Android, and the power goes"
fresh; run hy300-install; CUT="dd if=\"\$SR\" of=" run hy300-android; unset CUT
ok "before recovery is written: Linux still starts" 'rec linux && [ "$(cmd)" = boot-recovery ]'
run hy300-android
ok "running it again finishes the job" '[ $RC = 0 ] && rec stock'
fresh; run hy300-install; CUT="blockdev --setro \"\$REC\"" run hy300-android; unset CUT
ok "right after recovery is written: Android's recovery has its order to reset" 'rec stock && dd if=$MISC bs=2048 count=1 2>/dev/null | grep -aq -- "^--wipe_data"'
echo "E. no saved recovery of this projector (only another one's)"
fresh; run hy300-install; printf 'ZZ99zz99\0' > $T/dt/serial-number; run hy300-android
ok "refused, nothing changed" '[ $RC = 1 ] && rec linux && grep -q "no saved copy" $T/out'

echo "result: $pass passed, $fail failed"
[ "$fail" = 0 ]
