#!/bin/bash
# Desk test of the part of the startup script (linux/initramfs/init) that gives Android its recovery back: its functions
# wall, give_back and back_to_android are cut out of the file and run with busybox, against a stand-in stick and
# stand-in partitions. In a privileged Linux container that has busybox, from the repo root:
#   docker run --rm --privileged --network none -v /dev:/dev -v "$PWD/linux:/src:ro" hy300-build:arm64 bash /src/initramfs/test-back-to-android.sh
set -u
T=/t; mkdir -p $T/bb $T/mnt; pass=0; fail=0
BBX=$(command -v busybox || ls /opt/busybox-arm64/usr/bin/busybox /opt/busybox-arm64/bin/busybox 2>/dev/null | head -n 1)     # (the build container keeps the projector's there)
[ -n "$BBX" ] && "$BBX" --install -s $T/bb || { echo "needs a busybox that runs here"; exit 1; }
ok() { if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1)); else echo "  FAIL $1"; fail=$((fail + 1)); fi; }
{ printf 'ANDROID!stock'; head -c 262131 /dev/urandom; } > $T/stock.img
{ printf 'ANDROID!linux'; head -c 262131 /dev/urandom; } > $T/linux.img
N=stock-recovery-AB12cd34.img
stick() {
	local l; dd if=/dev/zero of=$T/s.img bs=1M count=8 2>/dev/null; mkfs.vfat $T/s.img >/dev/null; l=$(losetup -f --show $T/s.img)
	mount -t vfat "$l" $T/mnt; mkdir $T/mnt/hy300-linux; cp $T/linux.img $T/mnt/hy300-linux/u3rec.img; echo zip > $T/mnt/txupdate.zip
	cp $T/stock.img $T/mnt/hy300-linux/$N; (cd $T/mnt/hy300-linux && sha256sum $N > $N.sha256); umount $T/mnt; echo "$l"
}
cp /src/initramfs/hy300-give-back $T/bb/hy300-give-back
# the functions as they are in the file; only the paths that lead to this computer are changed
{ cat <<'EOS'
log() { echo "LOG $*" >> /t/log; }
bcb_set() { echo "bcb cleared" >> /t/order; }
sleep() { echo "sleep $1" >> /t/sleeps; /t/bb/usleep 20000; }
dmesg() { :; }
STOCK=1; NOBCB=1; WRAP=0; INSTALLED=${INSTALLED:-0}
EOS
for f in wall give_back back_to_android; do sed -n "/^$f() {/,/^}/p" /src/initramfs/init | sed '/^wall() {.*}$/q'; done |
	sed -e 's#/dev/tty1#/t/wall#g' -e 's#\[ -c /t/wall \]#true#' -e 's#> /t/wall#>> /t/wall#' -e 's#/run/recovery#/t/state#g' -e 's#/bin/hy300-give-back#/t/bb/hy300-give-back#' \
		-e 's#echo b > /proc/sysrq-trigger#echo restart >> /t/order; exit 0#' -e 's#/dev/sd\[a-z\]1#${STICKS:-/dev/none}#'
echo '[ -z "${EARLY:-}" ] || { give_back "$EARLY"; }; back_to_android "a test"'
} > $T/part.sh
for f in wall give_back back_to_android; do ok "$f is in the file" 'grep -q "^$f() {" $T/part.sh'; done
run() { rm -f $T/log $T/order $T/sleeps $T/state $T/wall; cp ${REC0:-$T/linux.img} $T/rec; head -c 4096 /dev/zero > $T/misc
	HY300_TEST=1 HY300_TEST_MISC=$T/misc HY300_TEST_REC=$T/rec HY300_TEST_SER=AB12cd34 PATH=$T/bb timeout 60 $T/bb/sh $T/part.sh > $T/out 2>&1; }
back() { cmp -s $T/rec $T/stock.img; }

echo "A. the stick was found, and then the start failed (its Linux part cannot be read, or no desktop)"
L=$(stick); EARLY=$L run
ok "Android's own recovery is back before the restart" 'back && [ "$(tail -1 $T/order)" = restart ] && [ "$(cat $T/state)" = android ]'
ok "nobody is told to wait ten minutes" '! grep -q "TEN MINUTES" $T/wall 2>/dev/null'
ok "the boot message was cleared first" '[ "$(head -1 $T/order)" = "bcb cleared" ]'
echo "B. it had not got that far: every stick is tried"
STICKS=$L run
ok "Android's own recovery is back" 'back && [ "$(tail -1 $T/order)" = restart ]'
echo "C. no stick, or none that helps"
run
ok "the wall says to let Android run for ten minutes, for 20 seconds, and then it restarts" 'grep -q "TEN MINUTES" $T/wall && grep -qx "sleep 20" $T/sleeps && [ "$(tail -1 $T/order)" = restart ] && ! back'
mount "$L" $T/mnt; rm $T/mnt/hy300-linux/$N; umount $T/mnt; EARLY=$L run
ok "the same with a stick that has no copy of Android's recovery" 'grep -q "TEN MINUTES" $T/wall && [ "$(tail -1 $T/order)" = restart ] && ! back'
losetup -d "$L"
echo "D. Linux is installed on the projector: recovery is not touched"
L=$(stick); INSTALLED=1 EARLY=$L STICKS=$L run
ok "nothing written, no waiting" '! back && [ ! -e $T/state ] && ! grep -q "TEN MINUTES" $T/wall 2>/dev/null && [ "$(tail -1 $T/order)" = restart ]'
losetup -d "$L"
echo "result: $pass passed, $fail failed"
[ "$fail" = 0 ]
