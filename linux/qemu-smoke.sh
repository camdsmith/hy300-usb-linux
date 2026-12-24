#!/usr/bin/env bash
# Desk test of the finished kernel and its startup script in QEMU's generic arm64 machine. No
# projector is involved. Needs qemu-system-aarch64 on this computer.
#
#   linux/qemu-smoke.sh stick   out/kernel/Image [LOG]    started the way the projector's bootloader does it
#                                                         from `recovery`, but with no stick: it must give up
#                                                         and restart into Android
#   linux/qemu-smoke.sh desktop out/kernel/Image [LOG]    a small stand-in for the Debian system: it must be
#                                                         mounted and its desktop started
#
# None of the board's own parts exist under QEMU, which is the point: the startup script has to survive
# every missing piece, say so in its log, and end the way it should. The test passes if every expected line
# is there, none of the bad ones is, and the machine restarts by itself in time.
set -uo pipefail
MODE=${1:-}
IMG=${2:-}
LOG=${3:-/tmp/hy300-qemu-smoke-$MODE.log}
LIMIT=${LIMIT:-240}
APPEND="console=ttyAMA0 rdinit=/init loglevel=7 panic=5 cpuidle.off=1"
case "$MODE" in
stick)
	# androidboot.storagemedia= is how the startup script knows the projector's own bootloader started it
	APPEND="$APPEND androidboot.storagemedia=emmc androidboot.mode=normal"
	wants=("stock profile" "session cap 0: none" "USB socket set to HOST" "lamp left off for the stick prompt" "no Debian root"
		"USB stick root (label HY300LINUX): not found after 15s" "back to Android: no root filesystem on a USB stick"
		"recovery: the projector's boot message cannot be read" "recovery is not Android's own: Android has to repair it")
	bads=("held at BROM download" "UDC=" "parking in MaskROM" "boot-mode register set to Loader" "gadget" "staying, log on the wall"
		"misc boot message now" "nbd-client" "root from the laptop" "staying up for the desktop" "desktop starting");;
desktop)
	APPEND="$APPEND hy300.qemutest=desktop"
	wants=("held at BROM download" "UDC=none" "Debian root mounted from qemu-test-tree" "usb-port 'device' for this boot only"
		"usb port mode: device" "desktop starting" "desktop up (pids" "boot-mode register set to Loader" "usb-port.once gone: yes"
		"this boot's log: /var/log/hy300/boots/boot-0001.log" "staying up for the desktop" "session cap 90s reached")
	bads=("gadget not configured (code" "no Debian root" "no desktop process");;
*) echo "usage: linux/qemu-smoke.sh stick|desktop IMAGE [LOG]"; exit 2;;
esac
[ -f "$IMG" ] || { echo "no kernel at '$IMG' (build one first: STEPS=kernel ./build-all.sh)"; exit 2; }
command -v qemu-system-aarch64 >/dev/null || { echo "needs qemu-system-aarch64"; exit 2; }
wants+=("init starting" "no /dev/watchdog" "evidence saved" "hy300.cap=3600" "sysrq: Resetting")
bads+=("Kernel panic" "Attempted to kill init" "not syncing" "Unable to handle kernel")

qemu-system-aarch64 -M virt -cpu cortex-a53 -smp 4 -m 1024 -nographic -no-reboot -kernel "$IMG" -append "$APPEND" > "$LOG" 2>&1 &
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
	grep -q "$want" "$LOG" && echo "PASS  saw: $want" || { echo "FAIL  missing: $want"; fail=1; }
done
for bad in "${bads[@]}"; do
	grep -q "$bad" "$LOG" && { echo "FAIL  found: $bad"; fail=1; } || echo "PASS  absent: $bad"
done
echo "restarted by itself after ${took}s; log: $LOG"
[ "$fail" = 0 ] && echo "QEMU SMOKE TEST PASSED ($MODE)" || { echo "QEMU SMOKE TEST FAILED ($MODE)"; exit 1; }
