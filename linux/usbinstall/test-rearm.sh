#!/bin/bash
# Desk test of the two steps that follow a start from the stick:
#   linux/initramfs/hy300-give-back                          Android's own recovery goes back into its partition
#   linux/rootfs/overlay/usr/local/sbin/hy300-stickboot-rearm    the stick is made ready for the next start
# on small FAT images behind loop devices; the projector's recovery and misc partitions are files. Run it in a
# privileged Linux container, from the repo root:
#   docker run --rm --privileged --network none -v /dev:/dev -v "$PWD/linux:/src:ro" hy300-build:arm64 bash /src/usbinstall/test-rearm.sh
# If busybox is there, hy300-give-back runs with busybox's own shell and tools, as on the projector. The last part cuts
# the power before every single command, and in the middle of every write to recovery.
# GIVE=/path and REARM=/path test other copies of the two scripts.
set -u
G=${GIVE:-/src/initramfs/hy300-give-back}
S=${REARM:-/src/rootfs/overlay/usr/local/sbin/hy300-stickboot-rearm}
T=/t; mkdir -p $T/bin $T/mnt $T/other $T/init/run
pass=0; fail=0
ok() { if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1)); else echo "  FAIL $1"; fail=$((fail + 1)); fi; }

# stand-ins: a desktop is running, sleep returns at once
printf '#!/bin/sh\nexit ${PIDOF_RC:-0}\n' > $T/bin/pidof
printf '#!/bin/sh\nexit 0\n' > $T/bin/sleep
chmod 755 $T/bin/*
BBX=$(command -v busybox || ls /opt/busybox-arm64/usr/bin/busybox /opt/busybox-arm64/bin/busybox 2>/dev/null | head -n 1)     # (the build container keeps the projector's there)
# (only a BusyBox that can run its own tools: an emulated arm64 one on an x86-64 computer cannot, under an older QEMU)
BB=""; if [ -n "$BBX" ] && [ "$("$BBX" sh -c 'echo abc | wc -c' 2>/dev/null)" = 4 ]; then mkdir -p $T/bb; "$BBX" --install -s $T/bb; BB=$T/bb; fi
echo "hy300-give-back runs with: ${BB:+busybox}${BB:-this system\'s sh and tools}" | sed "s#busybox$T/bb#busybox#"

{ printf 'ANDROID!stock'; head -c 262131 /dev/urandom; } > $T/stock.img      # Android's own recovery
{ printf 'ANDROID!linux'; head -c 262131 /dev/urandom; } > $T/linux.img      # our kernel
N=stock-recovery-AB12cd34.img
clear_misc() { head -c 4096 /dev/zero > $T/misc; }; clear_misc

# make a stick stand-in: IMAGE NAME-OF-THE-PACKAGE-FILE [ro]  -> prints the loop device
stick() {
	local l; rm -f "$1"; dd if=/dev/zero of="$1" bs=1M count=8 2>/dev/null; mkfs.vfat "$1" >/dev/null
	l=$(losetup -f --show "$1"); mount -t vfat "$l" $T/mnt
	mkdir $T/mnt/hy300-linux; cp $T/linux.img $T/mnt/hy300-linux/linux-recovery.img; echo zip > "$T/mnt/$2"
	cp $T/stock.img $T/mnt/hy300-linux/$N; (cd $T/mnt/hy300-linux && sha256sum $N > $N.sha256)
	umount $T/mnt
	if [ "${3:-}" = ro ]; then losetup -d "$l"; l=$(losetup -r -f --show "$1"); fi
	echo "$l"
}
spoil() {   # WHAT DEVICE: something wrong with the saved copy
	mount -t vfat "$2" $T/mnt
	case $1 in
	missing) rm $T/mnt/hy300-linux/$N;;
	"no checksum") rm $T/mnt/hy300-linux/$N.sha256;;
	damaged) printf X | dd of=$T/mnt/hy300-linux/$N bs=1 seek=5000 conv=notrunc 2>/dev/null;;
	"too short") head -c 100000 $T/stock.img > $T/mnt/hy300-linux/$N; (cd $T/mnt/hy300-linux && sha256sum $N > $N.sha256);;
	"another projector's") mv $T/mnt/hy300-linux/$N $T/mnt/hy300-linux/stock-recovery-ZZ99.img; mv $T/mnt/hy300-linux/$N.sha256 $T/mnt/hy300-linux/stock-recovery-ZZ99.img.sha256;;
	esac; umount $T/mnt
}
has() { local r; mount -t vfat -o ro "$1" $T/mnt 2>/dev/null; [ -e "$T/mnt/$2" ]; r=$?; umount $T/mnt 2>/dev/null; return $r; }
off() { has "$1" txupdate-pending.zip && ! has "$1" txupdate.zip; }
on() { has "$1" txupdate.zip && ! has "$1" txupdate-pending.zip; }
rec() { case "$(sha256sum < $T/rec)" in "$(sha256sum < $T/stock.img)") echo android;; "$(sha256sum < $T/linux.img)") echo linux;; *) echo MIXED;; esac; }
state() { cat $T/init/run/recovery 2>/dev/null; }
# (the shell is chosen here: the part with the power cuts needs bash, and the two with a stand-in for dd need a shell that
# uses it, which busybox's own does not)
give() {
	local sh=${SHELL_FOR:-${BB:+$BB/sh}}
	HY300_TEST=1 HY300_TEST_MISC="${MISC-$T/misc}" HY300_TEST_REC="${REC-$T/rec}" HY300_TEST_SER=AB12cd34 \
		PATH=${DDDIR:+$DDDIR:}${BB:+$BB:}$PATH "${sh:-sh}" $G $T/init/run/recovery "$@" > $T/give.txt 2>&1
}
# the rearm script calls hy300-give-back in the startup script's own small system: this stands in for that
cat > $T/bin/chroot <<EOC
#!/bin/sh
[ "\$2" = /bin/hy300-give-back ] || exit 9
echo again >> $T/called; [ -z "\${GIVE_FAILS:-}" ] || exit 1
HY300_TEST=1 HY300_TEST_SER=AB12cd34 exec sh $G $T/init\$3 "\$4"
EOC
chmod 755 $T/bin/chroot
rearm() { rm -f $T/called; PATH=$T/bin:$PATH HY300_TEST_DEVS="$1" HY300_TEST_MISC="${MISC-$T/misc}" HY300_TEST_REC="${REC-$T/rec}" HY300_TEST_SER=AB12cd34 HY300_TEST_INIT=$T/init HY300_TEST_LOCK=$T/lock HY300_TEST_NOTE=$T/note.txt ${SHELL_FOR:-sh} $S > $T/log.txt 2>&1; }

echo "=== 1. hy300-give-back"
echo "A. the usual start: our kernel is in recovery, the package is off"
L=$(stick $T/a.img txupdate-pending.zip); cp $T/linux.img $T/rec; give "$L"
ok "Android's own recovery is back, and it says so" '[ "$(rec)" = android ] && [ "$(state)" = android ] && grep -q "read back: OK" $T/give.txt'
ok "the package stays off, and nothing is left mounted" 'off "$L" && ! mount | grep -q hy300-give-back'
give "$L"; ok "once more: nothing to do" '[ "$(state)" = android ] && grep -q "already" $T/give.txt'
losetup -d "$L"
echo "B. Android handed straight over, so the package is still on: it goes off before recovery is touched"
L=$(stick $T/b.img txupdate.zip); cp $T/linux.img $T/rec; mkdir -p $T/dd
printf '#!/bin/sh\ncase "$*" in *of=%s/rec*) ls /run/hy300-give-back > %s/during;; esac\nexec /usr/bin/dd "$@"\n' $T $T > $T/dd/dd; chmod 755 $T/dd/dd
SHELL_FOR=/bin/sh DDDIR=$T/dd give "$L"
ok "off during the write and after it" 'grep -q txupdate-pending.zip $T/during && ! grep -q "txupdate.zip" $T/during && off "$L" && [ "$(rec)" = android ]'
losetup -d "$L"
echo "C. it cannot or must not be done: recovery stays exactly as it is"
for what in missing "no checksum" damaged "too short" "another projector's"; do
	L=$(stick $T/c.img txupdate.zip); spoil "$what" "$L"; cp $T/linux.img $T/rec; give "$L"
	ok "saved copy $what: says linux, and the package is off all the same" '[ "$(rec)" = linux ] && [ "$(state)" = linux ] && off "$L"'; losetup -d "$L"
done
L=$(stick $T/c.img txupdate-pending.zip); cp $T/linux.img $T/rec
{ printf boot-recovery; head -c 4000 /dev/zero; } > $T/misc2; MISC=$T/misc2 give "$L"; ok "the boot message is set" '[ "$(rec)" = linux ] && [ "$(state)" = linux ]'
MISC= give "$L"; ok "the boot message cannot be read" '[ "$(rec)" = linux ] && [ "$(state)" = linux ]'
head -c 10 /dev/zero > $T/misc2; MISC=$T/misc2 give "$L"; ok "only a part of it can be read" '[ "$(rec)" = linux ] && [ "$(state)" = linux ]'
REC= give "$L"; ok "there is no recovery partition" '[ "$(state)" = linux ]'
losetup -d "$L"; give /dev/none; ok "there is no stick" '[ "$(rec)" = linux ] && [ "$(state)" = linux ]'
L=$(stick $T/c.img txupdate.zip ro); give "$L"; ok "the package is on and the stick cannot be written" '[ "$(rec)" = linux ] && [ "$(state)" = linux ] && on "$L"'; losetup -d "$L"
echo "D. recovery does not take the write"
L=$(stick $T/d.img txupdate-pending.zip); cp $T/linux.img $T/rec; printf X | dd of=$T/rec bs=1 seek=9000 conv=notrunc 2>/dev/null
printf '#!/bin/sh\ncase "$*" in *of=%s/rec*) exec /usr/bin/dd "$@" count=0;; esac\nexec /usr/bin/dd "$@"\n' $T > $T/dd/dd; SHELL_FOR=/bin/sh DDDIR=$T/dd give "$L"
ok "tried twice, says linux" '[ "$(state)" = linux ] && [ "$(grep -c "did not read back right" $T/give.txt)" = 2 ] && off "$L"'
losetup -d "$L"
echo "E. several places to look: the one with our files is found"
X=$(stick $T/x.img txupdate-pending.zip); mount -t vfat "$X" $T/mnt; rm -r $T/mnt/hy300-linux; umount $T/mnt
L=$(stick $T/e.img txupdate-pending.zip); cp $T/linux.img $T/rec; give /dev/none "$X" "$L"
ok "Android's own recovery is back" '[ "$(rec)" = android ] && [ "$(state)" = android ]'; losetup -d "$X" "$L"

echo "=== 2. hy300-stickboot-rearm"
fresh() { cp $T/stock.img $T/rec; echo android > $T/init/run/recovery; rm -f $T/note.txt; }
echo "F. the usual start: recovery is Android's, the package is off"
L=$(stick $T/f.img txupdate-pending.zip); fresh; rearm "$L"
ok "the package is on again, no note, nothing tried a second time" 'on "$L" && grep -q "re-armed on" $T/log.txt && [ ! -e $T/note.txt ] && [ ! -e $T/called ]'
rearm "$L"; ok "once more: nothing changes" 'on "$L" && grep -q "already armed" $T/log.txt'; losetup -d "$L"
echo "G. the first try had failed: one more, and then it depends on what recovery really holds"
L=$(stick $T/g.img txupdate-pending.zip); fresh; cp $T/linux.img $T/rec; echo linux > $T/init/run/recovery; HY300_TEST_REC=$T/rec HY300_TEST_MISC=$T/misc rearm "$L"
ok "the second try works: the package is on" '[ -e $T/called ] && [ "$(rec)" = android ] && on "$L" && [ ! -e $T/note.txt ]'; losetup -d "$L"
for start in txupdate-pending.zip txupdate.zip; do
	L=$(stick $T/g.img $start); fresh; cp $T/linux.img $T/rec; GIVE_FAILS=1 rearm "$L"
	ok "it does not ($start): the stick is off, and the note says why" 'off "$L" && [ "$(rec)" = linux ] && grep -q "TEN MINUTES" $T/note.txt'; losetup -d "$L"
done
L=$(stick $T/g.img txupdate-pending.zip); fresh; cp $T/linux.img $T/rec; GIVE_FAILS=1 rearm "$L"
ok "the startup script says android and it is not true: not believed" 'off "$L" && [ -e $T/note.txt ]'
fresh; echo old > $T/note.txt; rearm "$L"; ok "a later good run takes the note away" 'on "$L" && [ ! -e $T/note.txt ]'; losetup -d "$L"
echo "H. the partition is held mounted read-only by something else"
L=$(stick $T/h.img txupdate-pending.zip); fresh; mount -t vfat -o ro "$L" $T/other; rearm "$L"
ok "the package is on all the same" '[ -e $T/other/txupdate.zip ] && grep -q "re-armed on" $T/log.txt && [ ! -e $T/note.txt ]'; umount $T/other; losetup -d "$L"
echo "I. the stick cannot be written at all"
L=$(stick $T/i.img txupdate-pending.zip ro); fresh; rearm "$L"
ok "five tries, then a note that names the file" 'off "$L" && [ "$(grep -c "could not rename" $T/log.txt)" = 5 ] && grep -q "txupdate-pending.zip" $T/note.txt'; losetup -d "$L"
echo "J. the stick is left alone"
L=$(stick $T/j.img txupdate-pending.zip); fresh; PIDOF_RC=1 rearm "$L"; ok "no desktop came up" 'off "$L" && grep -q "not re-arming" $T/log.txt'
MISC= rearm "$L"; ok "the boot message cannot be found" 'off "$L" && grep -q "not re-arming" $T/log.txt'
{ printf boot-recovery; head -c 4000 /dev/zero; } > $T/misc2; MISC=$T/misc2 rearm "$L"; ok "the boot message is set" 'off "$L" && grep -q "not clear" $T/log.txt'
cp $T/linux.img $T/rec; MISC=$T/misc2 rearm "$L"; ok "it is set and recovery is not Android's: nothing is written" 'off "$L" && [ "$(rec)" = linux ] && [ ! -e $T/called ]'
( flock 9; echo held > $T/held; /usr/bin/sleep 3; rm $T/held ) 9> $T/lock & fresh; while [ ! -e $T/held ]; do /usr/bin/sleep 0.1; done
rearm "$L" & p=$!; /usr/bin/sleep 1; off "$L"; first=$?; wait $p
ok "hy300-install is at work: it waits until that is done" '[ $first = 0 ] && [ ! -e $T/held ] && on "$L"'; losetup -d "$L"; L=$(stick $T/j.img txupdate-pending.zip)
cp $T/linux.img $T/rec; MISC=installed rearm "$L"; ok "it is set because Linux is installed: the stick is on, and the kernel stays" 'on "$L" && [ "$(rec)" = linux ] && [ ! -e $T/called ]'; losetup -d "$L"

echo "=== 3. the power goes before each command in turn, and in the middle of each write to recovery"
# Whatever was done by then: a recovery that is not Android's own must never meet a stick that is on (Android repairs it in
# its first minutes, and the stick would restart it in the middle), and the boot message must stay clear.
cat > $T/trap.sh <<'EOT'
set -T
__step() {
	[ "$BASHPID" = "$$" ] || return 0
	__n=$((__n + 1)); [ "$__n" = "$CUTAT" ] || return 0
	echo "$BASH_COMMAND" > /t/cutcmd
	case "$CUTMODE$BASH_COMMAND" in middd*'of="$REC"'*) /usr/bin/dd if="$f" of="$REC" bs=4096 count=20 conv=notrunc 2>/dev/null;; esac
	cp /t/k.img /t/cut.img         # what has reached the stick at this moment; what is still in memory is lost
	kill -9 $$
}
__n=0; trap __step DEBUG
EOT
# cuts WHICH PACKAGE-FILE-AT-THE-START RECOVERY-AT-THE-START
cuts() {
	local n=1 mode now armed first=yes; runs=0; bad=0; mixed=0
	while :; do
		for mode in before mid; do
			[ $mode = mid ] && { grep -q '^dd .*of="$REC"' $T/cutcmd 2>/dev/null || continue; }
			L=$(stick $T/k.img $2); fresh; cp $T/$3.img $T/rec; rm -f $T/cutcmd
			( export BASH_ENV=$T/trap.sh CUTAT=$n CUTMODE=$mode HY300_TEST_REC=$T/rec HY300_TEST_MISC=$T/misc; SHELL_FOR=bash $1 "$L"; : ) 2>/dev/null
			umount /run/hy300-stickfat /run/hy300-give-back 2>/dev/null
			[ -e $T/cutcmd ] || break 2
			runs=$((runs + 1)); now=$(rec); armed=no; has $T/cut.img txupdate.zip && armed=yes
			[ $now = MIXED ] && mixed=$((mixed + 1))
			# (a stick that was on at the start is on until the script gets to it: that is counted apart)
			if { [ $now = MIXED ] && [ $armed = yes ]; } || { [ $now = linux ] && [ $armed = yes ] && [ $2 = txupdate-pending.zip ]; } || [ -n "$(tr -d '\0' < $T/misc)" ]; then
				bad=$((bad + 1)); echo "       cut $mode: $(cat $T/cutcmd): recovery $now, stick on: $armed"
			fi
			losetup -d "$L"
		done
		n=$((n + 1))
	done
	losetup -d "$L"
}
for start in txupdate-pending.zip txupdate.zip; do
	cuts give $start linux
	ok "hy300-give-back, starting with $start: $runs cuts, $mixed with recovery half written, none dangerous" '[ $bad = 0 ] && [ $runs -gt 40 ] && [ $mixed -gt 0 ]'
done
cuts rearm txupdate-pending.zip stock
ok "hy300-stickboot-rearm, recovery is Android's: $runs cuts, none dangerous" '[ $bad = 0 ] && [ $runs -gt 40 ]'
export GIVE_FAILS=1; cuts rearm txupdate-pending.zip linux; unset GIVE_FAILS
ok "hy300-stickboot-rearm, recovery is not: $runs cuts, none dangerous" '[ $bad = 0 ] && [ $runs -gt 40 ]'

echo "result: $pass passed, $fail failed"
[ "$fail" = 0 ]
