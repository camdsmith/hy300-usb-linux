#!/bin/sh
# Desk test of hy300-stickboot-rearm (linux/rootfs/overlay/usr/local/sbin), on small FAT images
# behind loop devices. Run it in a privileged Linux container, from the repo root:
#   docker run --rm --privileged --network none -v "$PWD/linux:/src:ro" hy300-build:arm64 sh /src/usbinstall/test-rearm.sh
# Stand-ins: pidof says a desktop is running, sleep returns at once, the note goes to /t/note.txt.
# REARM=/path/to/another/copy tests that copy instead.
set -u
S=${REARM:-/src/rootfs/overlay/usr/local/sbin/hy300-stickboot-rearm}
T=/t; mkdir -p $T/bin $T/mnt $T/other
printf '#!/bin/sh\nexit ${PIDOF_RC:-0}\n' > $T/bin/pidof
printf '#!/bin/sh\nexit 0\n' > $T/bin/sleep
chmod 755 $T/bin/pidof $T/bin/sleep
head -c 4096 /dev/zero > $T/misc                     # the projector's boot message, clear
pass=0; fail=0
ok() { if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1)); else echo "  FAIL $1"; fail=$((fail + 1)); fi; }

# make a stick stand-in: IMAGE NAME-OF-THE-PACKAGE-FILE [ro]  -> prints the loop device
stick() {
	rm -f "$1"; dd if=/dev/zero of="$1" bs=1M count=8 2>/dev/null; mkfs.vfat "$1" >/dev/null
	l=$(losetup -f --show "$1"); mount -t vfat "$l" $T/mnt
	mkdir $T/mnt/hy300-linux; echo img > $T/mnt/hy300-linux/u3rec.img; echo zip > "$T/mnt/$2"
	umount $T/mnt
	if [ "${3:-}" = ro ]; then losetup -d "$l"; l=$(losetup -r -f --show "$1"); fi
	echo "$l"
}
has() { mount -t vfat -o ro "$1" $T/mnt 2>/dev/null; [ -e "$T/mnt/$2" ]; r=$?; umount $T/mnt 2>/dev/null; return $r; }
run() { PATH=$T/bin:$PATH HY300_TEST_DEVS="$1" HY300_TEST_MISC="${MISC-$T/misc}" HY300_TEST_NOTE=$T/note.txt sh $S > $T/log.txt 2>&1; }

echo "A. the package is waiting: it is renamed back"
L=$(stick $T/a.img txupdate-pending.zip); rm -f $T/note.txt; run "$L"
ok "txupdate.zip is there" 'has "$L" txupdate.zip'
ok "txupdate-pending.zip is gone" '! has "$L" txupdate-pending.zip'
ok "log says re-armed" 'grep -q "re-armed on" $T/log.txt'
ok "no note" '[ ! -e $T/note.txt ]'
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
MISC=installed run "$L"
ok "set because Linux is installed: renamed back" 'has "$L" txupdate.zip'
losetup -d "$L"

echo "result: $pass passed, $fail failed"
[ "$fail" = 0 ]
