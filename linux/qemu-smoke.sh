#!/usr/bin/env bash
# Desk test of the exact kernel + initramfs that will be sent to the projector,
# in QEMU's generic arm64 machine (no projector involved).
#
#   linux/qemu-smoke.sh out/linux-v1/Image
#   ALSO_WANT='kernel has no networking: ACM console only' \
#       linux/qemu-smoke.sh out/linux-mini/Image out/linux-mini/qemu-smoke.log
#
# ALSO_WANT ('|'-separated) only ADDS required lines for a particular build; the
# lines below are always required. MACHINE (default virt) picks QEMU's machine:
# MACHINE=virt,virtualization=on starts the kernel at EL2, as BL31 does on the board.
#
# The board-specific parts do not exist under QEMU, which is the point: init
# must survive every missing piece (boot-mode register, vendor tree region,
# watchdog, USB controller), log each one, and take its "USB did not come up"
# paths and end by parking itself. PASS needs all of the expected lines, none
# of the fatal ones, and the guest to restart by itself within the time limit.
set -uo pipefail
IMG=${1:?Image path}
LOG=${2:-/tmp/hy300-qemu-smoke.log}
LIMIT=${LIMIT:-240}

# QEMU_TEST=fallback: init sees hy300.qemutest=fallback in /chosen/bootargs (QEMU's
# -append; the kernel's own command line is forced) and raises its cap to 300 s, so
# the run ends on the no-USB path instead: code 1 (no UDC), Loader reboot at 120 s.
APPEND="console=ttyAMA0 rdinit=/init loglevel=7 panic=5 cpuidle.off=1"
[ "${QEMU_TEST:-}" = fallback ] && APPEND="$APPEND hy300.qemutest=fallback"
[ "${QEMU_TEST:-}" = desktop ] && APPEND="$APPEND hy300.qemutest=desktop"
# stock / stockdesk (26 Nov): the VARIANT=stock kernel (hy300.boot=stock forced on its command line).
# stock: no stick under QEMU, so init must go back to Android (clear misc, sysrq reset).
# stockdesk: the stand-in Debian tree of the desktop test, so the stock desktop path runs.
[ "${QEMU_TEST:-}" = stockdesk ] && APPEND="$APPEND hy300.qemutest=desktop"
[ "${QEMU_TEST:-}" = stock ] && APPEND="$APPEND hy300.qemutest=stock"
# u3stick (27 Nov): the desk3 kernel as unit 3's vendor U-Boot starts it from `recovery`: U-Boot's
# androidboot.storagemedia= in /chosen/bootargs selects the stock profile, hy300.nobcb=1 is forced.
# No stick under QEMU: init must STAY (log on the wall, nothing written), so the guest is stopped
# after RUNFOR seconds instead of being expected to reset.
[ "${QEMU_TEST:-}" = u3stick ] && APPEND="$APPEND androidboot.storagemedia=emmc androidboot.mode=normal"
# u2wrap (28 Nov): the desk3 kernel as unit 2's vendor U-Boot starts it from the SD card through
# wrap-dtb.py (our tree's /chosen says hy300.dtbwrap=1, no storagemedia): the desktop path with the
# stand-in tree, standalone: no Loader preset, no session cap from the command line (QEMU's 90 s stays).
[ "${QEMU_TEST:-}" = u2wrap ] && APPEND="$APPEND hy300.dtbwrap=1 hy300.qemutest=desktop"
# u2wrapstick (28 Nov): unit 2's SD-card boot with the stick profile (storagemedia + dtbwrap): no stick and
# no card under QEMU, so: host mode, the short stick window, no card root to fall back to, then stay.
[ "${QEMU_TEST:-}" = u2wrapstick ] && APPEND="$APPEND androidboot.storagemedia=usb hy300.dtbwrap=1"
qemu-system-aarch64 -M "${MACHINE:-virt}" -cpu cortex-a53 -smp 4 -m 1024 -nographic -no-reboot \
	-kernel "$IMG" \
	-append "$APPEND" \
	> "$LOG" 2>&1 &
QPID=$!
start=$(date +%s)
while kill -0 "$QPID" 2>/dev/null; do
	if { [ "${QEMU_TEST:-}" = u3stick ] || [ "${QEMU_TEST:-}" = u2wrapstick ]; } && [ $(( $(date +%s) - start )) -ge "${RUNFOR:-75}" ]; then
		kill "$QPID" 2>/dev/null; echo "u3stick: guest stopped after ${RUNFOR:-75}s (it is meant to stay up)"; break
	fi
	if [ $(( $(date +%s) - start )) -ge "$LIMIT" ]; then
		kill "$QPID" 2>/dev/null
		echo "FAIL: guest still running after ${LIMIT}s (log: $LOG)"
		exit 1
	fi
	sleep 2
done
took=$(( $(date +%s) - start ))

fail=0
also=()
[ -n "${ALSO_WANT:-}" ] && IFS='|' read -r -a also <<< "$ALSO_WANT"
# Under QEMU init sets its session cap to 60 s, so the run ends on the parking
# path (park-maskrom: boot-mode register, then sysrq reset) before the 90 s
# no-USB path. The forced kernel command line must be the one actually used.
if [ "${QEMU_TEST:-}" = fallback ]; then
	# 25 Nov: the no-USB path parks in MaskROM (sysrq reset), no longer a Loader reboot.
	wants=("session cap 300s (extend" "gadget not configured (code 1)" "parking in MaskROM at 120s after boot"
		"sysrq: Resetting")
	for bad in "session cap 300s reached" "Restarting system with command 'loader'"; do
		grep -q "$bad" "$LOG" && { echo "FAIL  fallback run took another path: $bad"; fail=1; } || echo "PASS  absent: $bad"
	done
elif [ "${QEMU_TEST:-}" = desktop ]; then
	# 26 Nov: the desktop path with a stand-in Debian tree: mounted, boot log kept, the one-boot
	# usb-port file used and removed, desktop seen up, register to Loader, NO park for the missing
	# host; the run still ends by the (90 s) session cap.
	wants=("Debian root mounted from qemu-test-tree" "usb-port 'device' for this boot only" "usb port mode: device"
		"desktop starting" "desktop up (pids" "boot-mode register set to Loader" "usb-port.once gone: yes"
		"staying up for the desktop" "session cap 90s reached" "sysrq: Resetting")
	for bad in "gadget not configured (code" "no Debian root" "no desktop process"; do
		grep -q "$bad" "$LOG" && { echo "FAIL  desktop run took another path: $bad"; fail=1; } || echo "PASS  absent: $bad"
	done
elif [ "${QEMU_TEST:-}" = u2wrap ]; then
	wants=("through the wrapper (hy300.dtbwrap=1): standalone" "Debian root mounted from qemu-test-tree" "desktop starting"
		"desktop up (pids" "standalone (WRAP), boot-mode register left alone" "session cap 90s reached" "sysrq: Resetting")
	for bad in "boot-mode register set to Loader" "preset to Loader" "stock profile" "USB socket set to HOST" "no Debian root"; do
		grep -q "$bad" "$LOG" && { echo "FAIL  u2wrap run took another path: $bad"; fail=1; } || echo "PASS  absent: $bad"
	done
elif [ "${QEMU_TEST:-}" = stock ]; then
	wants=("started by the vendor U-Boot (hy300.boot=stock)" "USB socket set to HOST" "USB stick root (label HY300LINUX): not found"
		"no Debian root (ext4 labelled HY300LINUX)" "back to Android: no root filesystem on a USB stick" "no misc partition on the eMMC" "sysrq: Resetting")
	for bad in "held at BROM download" "UDC=" "parking in MaskROM" "boot-mode register set to Loader" "gadget"; do
		grep -q "$bad" "$LOG" && { echo "FAIL  stock run took a unit 2 path: $bad"; fail=1; } || echo "PASS  absent: $bad"
	done
elif [ "${QEMU_TEST:-}" = u3stick ]; then
	# 29 Nov: no stick on the recovery route = back to Android (restart), no longer "stay on the wall".
	wants=("stock profile" "session cap 0: none" "USB socket set to HOST" "lamp left off for the stick prompt"
		"USB stick root (label HY300LINUX): not found after 15s" "back to Android: no root filesystem on a USB stick" "sysrq: Resetting")
	for bad in "held at BROM download" "UDC=" "parking in MaskROM" "boot-mode register set to Loader" "gadget" "staying, log on the wall" \
		"misc boot message now" "nbd-client" "root from the laptop"; do
		grep -q "$bad" "$LOG" && { echo "FAIL  u3stick run took another path: $bad"; fail=1; } || echo "PASS  absent: $bad"
	done
elif [ "${QEMU_TEST:-}" = u2wrapstick ]; then
	wants=("stock profile" "through the wrapper (hy300.dtbwrap=1): standalone" "session cap 0: none" "USB socket set to HOST"
		"USB stick root (label HY300LINUX): not found after 15s" "staying, log on the wall")
	for bad in "preset to Loader" "boot-mode register set to Loader" "back to Android" "the SD card's own root" \
		"misc boot message now" "sysrq: Resetting" "nbd-client" "root from the laptop"; do
		grep -q "$bad" "$LOG" && { echo "FAIL  u2wrapstick run took another path: $bad"; fail=1; } || echo "PASS  absent: $bad"
	done
elif [ "${QEMU_TEST:-}" = stockdesk ]; then
	wants=("started by the vendor U-Boot (hy300.boot=stock)" "USB socket set to HOST" "Debian root mounted from qemu-test-tree"
		"usb port mode: host" "desktop starting" "desktop up (pids" "no misc partition on the eMMC" "session cap 90s reached" "sysrq: Resetting")
	for bad in "held at BROM download" "UDC=" "boot-mode register set to Loader" "back to Android" "gadget not configured"; do
		grep -q "$bad" "$LOG" && { echo "FAIL  stock desktop run took another path: $bad"; fail=1; } || echo "PASS  absent: $bad"
	done
else
	wants=("session cap 60s (extend" "session cap 60s reached" "sysrq: Resetting")
fi
nodesk=("no Debian root" "usb port mode: auto")
[ "${QEMU_TEST:-}" = desktop ] && nodesk=("this boot's log: /var/log/hy300/boots/boot-0001.log")
[ "${QEMU_TEST:-}" = u2wrap ] && nodesk=("this boot's log: /var/log/hy300/boots/boot-0001.log")
[ "${QEMU_TEST:-}" = stockdesk ] && nodesk=("this boot's log: /var/log/hy300/boots/boot-0001.log")
[ "${QEMU_TEST:-}" = stock ] && nodesk=()
[ "${QEMU_TEST:-}" = u3stick ] && nodesk=("no Debian root")
[ "${QEMU_TEST:-}" = u2wrapstick ] && nodesk=("no Debian root")
common=("held at BROM download" "UDC=none")
case "${QEMU_TEST:-}" in stock|stockdesk|u3stick|u2wrapstick) common=();; esac
# CAP_TOKEN: the cap on the kernel's own command line (mini 240; card 0 since 26 Nov).
# 26 Nov: the register is HELD at MaskROM until the console or the desktop works (no early
# Loader preset since 25 Nov); no SD card under QEMU, so no Debian root and no desktop, which
# must leave the old parking paths unchanged.
for want in "init starting" ${common[@]+"${common[@]}"} "no /dev/watchdog" "evidence saved" \
	"${CAP_TOKEN:-hy300.cap=240}" ${nodesk[@]+"${nodesk[@]}"} \
	"${wants[@]}" ${also[@]+"${also[@]}"}; do
	grep -q "$want" "$LOG" && echo "PASS  saw: $want" || { echo "FAIL  missing: $want"; fail=1; }
done
fatal=("Kernel panic" "Attempted to kill init" "not syncing" "Unable to handle kernel")
case "${QEMU_TEST:-}" in desktop|stockdesk|u2wrap) ;; *) fatal+=("staying up for the desktop" "desktop starting");; esac
for bad in "${fatal[@]}"; do
	grep -q "$bad" "$LOG" && { echo "FAIL  fatal: $bad"; fail=1; } || echo "PASS  absent: $bad"
done
echo "guest restarted by itself after ${took}s; log: $LOG"
[ "$fail" = 0 ] && echo "QEMU SMOKE TEST PASSED" || { echo "QEMU SMOKE TEST FAILED"; exit 1; }
