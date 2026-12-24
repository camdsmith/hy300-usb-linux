#!/usr/bin/env bash
# Desk test of the finished kernel and its startup script in QEMU's generic arm64 machine, about two minutes each. No
# projector is involved. Needs qemu-system-aarch64; the last two also need cpio, and mke2fs or the build container.
#
#   linux/qemu-smoke.sh stick   out/kernel/Image [LOG]    no stick: it must give up and restart into Android
#   linux/qemu-smoke.sh desktop out/kernel/Image [LOG]    a tiny Linux system on a stand-in for the stick: it must be
#                                                         mounted, its desktop started, and the log kept on it
#   linux/qemu-smoke.sh broken  out/kernel/Image [LOG]    the same with a filesystem that cannot be mounted: back to Android
#
# None of the board's own parts exist under QEMU, which is the point: the startup script has to survive every missing
# piece, say so in its log, and end the way it should. The test passes if every expected line is there, none of the bad
# ones is, and the machine restarts by itself in time. (linux/initramfs/test-init.sh tries many more situations, but
# without the kernel.)
set -uo pipefail
MODE=${1:-}
IMG=${2:-}
LOG=${3:-/tmp/hy300-qemu-smoke-$MODE.log}
LIMIT=${LIMIT:-300}
BACK=("back to Android: " "recovery: the projector's boot message cannot be read" "recovery is not Android's own: Android has to repair it")
wants=("startup script, Linux" "no /dev/watchdog" "internal storage: 0 parts" "no misc partition" "sysrq: Resetting")
bads=("Kernel panic" "Attempted to kill init" "not syncing" "Unable to handle kernel" "not found$" "syntax error")
case "$MODE" in
stick)
	wants+=("USB stick root (label HY300LINUX): not found after 90s" "no USB stick with Linux on it after 90s" "${BACK[@]}")
	bads+=("desktop starting" "desk test");;
desktop)
	wants+=("USB stick root (label HY300LINUX): /dev/loop0 after 0s" "Linux system on /dev/loop0, Debian test" "desktop starting"
		"desktop up (pids" "no USB network adapter" "desk test over; kept on the stick: boot-0001.dmesg boot-0001.log counter last.log")
	bads+=("back to Android");;
broken)
	wants+=("USB stick root (label HY300LINUX): /dev/loop0 after 0s" "the Linux system on /dev/loop0 cannot be mounted" "${BACK[@]}")
	bads+=("desktop starting" "desk test over");;
*) echo "usage: linux/qemu-smoke.sh stick|desktop|broken IMAGE [LOG]"; exit 2;;
esac
[ -f "$IMG" ] || { echo "no kernel at '$IMG' (build one first: STEPS=kernel ./build-all.sh)"; exit 2; }
command -v qemu-system-aarch64 >/dev/null || { echo "needs qemu-system-aarch64"; exit 2; }

# The stand-in for the stick goes into the machine's memory, beside the startup system that the kernel carries: a small
# ext4 filesystem, and a script (/desk-test, which the startup script runs if it is there) that fills it and makes it a disk.
ADD=()
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
if [ "$MODE" != stick ]; then
	disk="$W/desk-test.ext4"
	make() { echo "dd if=/dev/zero of=$1 bs=1048576 count=16 2>/dev/null && mke2fs -q -F -t ext4 -L HY300LINUX $1"; }
	box="hy300-build:$(case "$(uname -m)" in arm64|aarch64) echo arm64;; *) echo x86;; esac)"
	PATH=$PATH:/sbin:/usr/sbin sh -c "$(make "$disk")" 2>/dev/null ||
		docker run --rm "$box" sh -c "$(make /tmp/disk) && cat /tmp/disk" > "$disk" ||
		{ echo "needs a working mke2fs (e2fsprogs), or the build container (run ./build-all.sh first)"; exit 2; }
	cat > "$W/desk-test" <<'EOT'
losetup /dev/loop0 /desk-test.ext4; mkdir /desk; mount -t ext4 /dev/loop0 /desk
mkdir -p /desk/bin /desk/proc /desk/sys /desk/dev /desk/run /desk/tmp /desk/etc/hy300 /desk/usr/local/sbin
cp /bin/busybox /desk/bin/busybox; ln -s busybox /desk/bin/sh; ln -s busybox /desk/bin/sleep
echo test > /desk/etc/debian_version; : > /desk/etc/hy300/desktop
printf '#!/bin/sh\n/bin/sleep 100000\n' > /desk/bin/Xorg
printf '#!/bin/sh\n/bin/Xorg\n' > /desk/usr/local/sbin/hy300-desktop-start
chmod 755 /desk/bin/Xorg /desk/usr/local/sbin/hy300-desktop-start
umount /desk
EOT
	if [ "$MODE" = broken ]; then
		# a feature flag that no kernel knows
		echo "printf '\\200' | dd of=/dev/loop0 bs=1 seek=1123 conv=notrunc 2>/dev/null; sync" >> "$W/desk-test"
	else
		echo '( sleep 100; log "desk test over; kept on the stick: $(echo $(ls /mnt/root/var/log/hy300/boots))"; sync; echo b > /proc/sysrq-trigger ) &' >> "$W/desk-test"
	fi
	(cd "$W" && printf 'desk-test\ndesk-test.ext4\n' | cpio -o -H newc 2>/dev/null | gzip -1 > add.cpio.gz) || exit 2
	ADD=(-initrd "$W/add.cpio.gz")
fi

qemu-system-aarch64 -M virt -cpu cortex-a53 -smp 4 -m 1024 -nographic -no-reboot -kernel "$IMG" ${ADD[@]+"${ADD[@]}"} > "$LOG" 2>&1 &
QPID=$!
start=$(date +%s)
while kill -0 "$QPID" 2>/dev/null; do
	if [ $(( $(date +%s) - start )) -ge "$LIMIT" ]; then
		kill "$QPID" 2>/dev/null
		echo "FAIL: still running after ${LIMIT}s (log: $LOG)"
		exit 1
	fi
	sleep 2
done
took=$(( $(date +%s) - start ))

fail=0
for want in "${wants[@]}"; do
	grep -qF -- "$want" "$LOG" && echo "PASS  saw: $want" || { echo "FAIL  missing: $want"; fail=1; }
done
for bad in "${bads[@]}"; do
	tr -d '\r' < "$LOG" | grep -q -- "$bad" && { echo "FAIL  found: $bad"; fail=1; } || echo "PASS  absent: $bad"
done
echo "restarted by itself after ${took}s; log: $LOG"
[ "$fail" = 0 ] && echo "QEMU SMOKE TEST PASSED ($MODE)" || { echo "QEMU SMOKE TEST FAILED ($MODE)"; exit 1; }
