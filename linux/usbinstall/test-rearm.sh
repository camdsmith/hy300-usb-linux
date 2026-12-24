#!/bin/bash
# Desk test of hy300-stickboot-rearm (linux/rootfs/overlay/usr/local/sbin), on small FAT images
# behind loop devices. Run it in a privileged Linux container, from the repo root:
#   docker run --rm --privileged --network none -v /dev:/dev -v "$PWD/linux:/src:ro" hy300-build:arm64 bash /src/usbinstall/test-rearm.sh
# Stand-ins: pidof says a desktop is running, sleep returns at once, the note goes to /t/note.txt, and the
# projector's recovery partition is a file. The last part cuts the power before every single command, and in
# the middle of every write to recovery.
# REARM=/path/to/another/copy tests that copy instead.
set -u
S=${REARM:-/src/rootfs/overlay/usr/local/sbin/hy300-stickboot-rearm}
T=/t; mkdir -p $T/bin $T/mnt $T/other
printf '#!/bin/sh\nexit ${PIDOF_RC:-0}\n' > $T/bin/pidof
# sleep: returns at once; if /t/snap is there, it keeps what recovery and the stick hold at that moment
printf '#!/bin/sh\n[ -e /t/snap ] || exit 0\nn=$(($(cat /t/snap) + 1)); echo $n > /t/snap; cp /t/rec /t/rec.$n; sync; cp /t/a.img /t/a.$n\n' > $T/bin/sleep
chmod 755 $T/bin/pidof $T/bin/sleep
head -c 4096 /dev/zero > $T/misc                     # the projector's boot message, clear
{ printf 'ANDROID!stock'; head -c 262131 /dev/urandom; } > $T/stock.img      # Android's own recovery
{ printf 'ANDROID!linux'; head -c 262131 /dev/urandom; } > $T/linux.img      # our kernel
N=stock-recovery-AB12cd34.img; cp $T/linux.img $T/rec
pass=0; fail=0
ok() { if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1)); else echo "  FAIL $1"; fail=$((fail + 1)); fi; }

# make a stick stand-in: IMAGE NAME-OF-THE-PACKAGE-FILE [ro]  -> prints the loop device
stick() {
	rm -f "$1"; dd if=/dev/zero of="$1" bs=1M count=8 2>/dev/null; mkfs.vfat "$1" >/dev/null
	l=$(losetup -f --show "$1"); mount -t vfat "$l" $T/mnt
	mkdir $T/mnt/hy300-linux; cp $T/linux.img $T/mnt/hy300-linux/u3rec.img; echo zip > "$T/mnt/$2"
	cp $T/stock.img $T/mnt/hy300-linux/$N; (cd $T/mnt/hy300-linux && sha256sum $N > $N.sha256)
	umount $T/mnt
	if [ "${3:-}" = ro ]; then losetup -d "$l"; l=$(losetup -r -f --show "$1"); fi
	echo "$l"
}
has() { local r; mount -t vfat -o ro "$1" $T/mnt 2>/dev/null; [ -e "$T/mnt/$2" ]; r=$?; umount $T/mnt 2>/dev/null; return $r; }
run() { PATH=$T/bin:$PATH HY300_TEST_DEVS="$1" HY300_TEST_MISC="${MISC-$T/misc}" HY300_TEST_REC="${REC-$T/rec}" HY300_TEST_SER=AB12cd34 HY300_TEST_LOCK=$T/lock HY300_TEST_NOTE=$T/note.txt ${SHELL_FOR:-sh} $S > $T/log.txt 2>&1; }
rec() { case "$(sha256sum < $T/rec)" in "$(sha256sum < $T/stock.img)") echo android;; "$(sha256sum < $T/linux.img)") echo linux;; *) echo MIXED;; esac; }

echo "A. the package is waiting: it is renamed back"
L=$(stick $T/a.img txupdate-pending.zip); rm -f $T/note.txt; echo 0 > $T/snap; run "$L"; rm $T/snap
ok "txupdate.zip is there" 'has "$L" txupdate.zip'
ok "txupdate-pending.zip is gone" '! has "$L" txupdate-pending.zip'
ok "log says re-armed" 'grep -q "re-armed on" $T/log.txt'
ok "no note" '[ ! -e $T/note.txt ]'
ok "and Android's own recovery is back in its place" '[ "$(rec)" = android ] && grep -q "read back: OK" $T/log.txt'
ok "in two steps: recovery first, the package only after the minute" 'cmp -s $T/rec.1 $T/linux.img && cmp -s $T/rec.2 $T/stock.img && has $T/a.2 txupdate-pending.zip && ! has $T/a.2 txupdate.zip'
losetup -d "$L"

echo "B. already armed: nothing changes"
L=$(stick $T/b.img txupdate.zip); run "$L"
ok "txupdate.zip still there" 'has "$L" txupdate.zip'
ok "log says already armed" 'grep -q "already armed" $T/log.txt'
ok "no note" '[ ! -e $T/note.txt ]'
losetup -d "$L"

echo "C. the partition is held mounted read-only by something else"
L=$(stick $T/c.img txupdate-pending.zip); mount -t vfat -o ro "$L" $T/other; run "$L"
ok "txupdate.zip is there" '[ -e $T/other/txupdate.zip ]'
ok "log says re-armed" 'grep -q "re-armed on" $T/log.txt'
ok "no note" '[ ! -e $T/note.txt ]'
umount $T/other; losetup -d "$L"

echo "D. the stick cannot be written at all: five tries, then a note"
L=$(stick $T/d.img txupdate-pending.zip ro); run "$L"
ok "txupdate-pending.zip still there" 'has "$L" txupdate-pending.zip'
ok "five tries in the log" '[ "$(grep -c "could not rename" $T/log.txt)" = 5 ]'
ok "note written, names the file to rename" 'grep -q "txupdate-pending.zip" $T/note.txt'
losetup -d "$L"

echo "E. a later good run takes the old note away"
L=$(stick $T/e.img txupdate-pending.zip); run "$L"
ok "txupdate.zip is there" 'has "$L" txupdate.zip'
ok "note removed" '[ ! -e $T/note.txt ]'
losetup -d "$L"

echo "F. no desktop came up: the stick is left alone"
L=$(stick $T/f.img txupdate-pending.zip); PIDOF_RC=1 run "$L"
ok "txupdate-pending.zip still there" 'has "$L" txupdate-pending.zip'
ok "log says not re-arming" 'grep -q "not re-arming" $T/log.txt'
losetup -d "$L"

echo "G. Linux cannot find the projector's boot message, or it is set: the stick is left alone"
L=$(stick $T/g.img txupdate-pending.zip); MISC= run "$L"
ok "not found: txupdate-pending.zip still there, and the log says why" 'has "$L" txupdate-pending.zip && grep -q "not re-arming" $T/log.txt'
{ printf boot-recovery; head -c 4000 /dev/zero; } > $T/misc2; MISC=$T/misc2 run "$L"
ok "set: the same" 'has "$L" txupdate-pending.zip && grep -q "not clear" $T/log.txt'
cp $T/linux.img $T/rec; MISC=installed run "$L"
ok "set because Linux is installed: renamed back, and the kernel stays in recovery" 'has "$L" txupdate.zip && [ "$(rec)" = linux ]'
losetup -d "$L"

echo "H. Android handed straight over, so the package is still switched on: it is off while recovery is written"
L=$(stick $T/h.img txupdate.zip); cp $T/linux.img $T/rec
printf '#!/bin/sh\ncase "$*" in *of=%s/rec*) mount | grep -q /run/hy300-stickfat; ls /run/hy300-stickfat > %s/during;; esac\nexec /usr/bin/dd "$@"\n' $T $T > $T/bin/dd; chmod 755 $T/bin/dd
run "$L"; rm $T/bin/dd
ok "off during the write, on again after it" 'grep -q txupdate-pending.zip $T/during && ! grep -q "txupdate.zip" $T/during && has "$L" txupdate.zip && [ "$(rec)" = android ]'
losetup -d "$L"

echo "I. there is no good copy of Android's recovery: recovery is left alone, the stick stays off, and a note says why"
for what in missing damaged short; do for start in txupdate-pending.zip txupdate.zip; do
	L=$(stick $T/i.img $start); cp $T/linux.img $T/rec; rm -f $T/note.txt; mount -t vfat "$L" $T/mnt
	case $what in missing) rm $T/mnt/hy300-linux/$N;; damaged) printf X | dd of=$T/mnt/hy300-linux/$N bs=1 seek=5000 conv=notrunc 2>/dev/null;;
	short) head -c 100000 $T/stock.img > $T/mnt/hy300-linux/$N; (cd $T/mnt/hy300-linux && sha256sum $N > $N.sha256);; esac
	umount $T/mnt; run "$L"
	ok "$what, $start: recovery untouched, the stick off, the note there" '[ "$(rec)" = linux ] && ! has "$L" txupdate.zip && has "$L" txupdate-pending.zip && grep -q "TEN MINUTES" $T/note.txt'
	losetup -d "$L"
done; done

echo "J. recovery does not take the write"
L=$(stick $T/j.img txupdate-pending.zip); cp $T/linux.img $T/rec; rm -f $T/note.txt
printf '#!/bin/sh\ncase "$*" in *of=%s/rec*) exec /usr/bin/dd "$@" count=0;; esac\nexec /usr/bin/dd "$@"\n' $T > $T/bin/dd; chmod 755 $T/bin/dd
printf 'X' | dd of=$T/rec bs=1 seek=9000 conv=notrunc 2>/dev/null; run "$L"; rm $T/bin/dd
ok "tried twice in each step, the stick stays switched off, and the note says what to do" 'has "$L" txupdate-pending.zip && [ "$(grep -c "did not read back right" $T/log.txt)" = 4 ] && grep -q "TEN MINUTES" $T/note.txt'
losetup -d "$L"

echo "K. the power goes before each command in turn, and in the middle of each write to recovery"
# Whatever was done by then: a half-written recovery must never meet a stick that is switched on (Android would
# send the projector there) and the boot message must stay clear.
cat > $T/trap.sh <<'EOT'
set -T
__step() {
	[ "$BASHPID" = "$$" ] || return 0
	__n=$((__n + 1)); [ "$__n" = "$CUTAT" ] || return 0
	echo "$BASH_COMMAND" > /t/cutcmd
	case "$CUTMODE$BASH_COMMAND" in middd*'of="$REC"'*) /usr/bin/dd if="$f" of="$REC" bs=4096 count=20 conv=notrunc 2>/dev/null;; esac
	kill -9 $$
}
__n=0; trap __step DEBUG
EOT
for start in txupdate-pending.zip txupdate.zip; do
	n=1; runs=0; bad=0; mixed=0
	while :; do
		for mode in before mid; do
			[ $mode = mid ] && { grep -q '^dd .*of="$REC"' $T/cutcmd 2>/dev/null || continue; }
			L=$(stick $T/k.img $start); cp $T/linux.img $T/rec; rm -f $T/cutcmd
			( export BASH_ENV=$T/trap.sh CUTAT=$n CUTMODE=$mode; SHELL_FOR=bash run "$L" ) 2>/dev/null
			[ -z "${SHOW:-}" ] || echo "$n $mode $(rec): $(cat $T/cutcmd 2>/dev/null)"
			umount /run/hy300-stickfat 2>/dev/null
			[ -e $T/cutcmd ] || break 2
			runs=$((runs + 1)); now=$(rec); armed=no; has "$L" txupdate.zip && armed=yes
			[ $now = MIXED ] && mixed=$((mixed + 1))
			if { [ $now = MIXED ] && [ $armed = yes ]; } || [ -n "$(tr -d '\0' < $T/misc)" ]; then
				bad=$((bad + 1)); echo "       cut $mode: $(cat $T/cutcmd): recovery $now, stick on: $armed"
			fi
			losetup -d "$L"
		done
		n=$((n + 1))
	done
	losetup -d "$L"
	ok "starting with $start: $runs cuts, $mixed of them with recovery half written, none of them dangerous" '[ $bad = 0 ] && [ $runs -gt 40 ] && [ $mixed -gt 0 ]'
done

echo "result: $pass passed, $fail failed"
[ "$fail" = 0 ]
