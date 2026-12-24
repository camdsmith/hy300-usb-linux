#!/system/bin/sh
# Starts Linux from this USB stick on an HY300 projector with the TXCZ board (Rockchip RK3326S, Android 12, device name
# rk3326_sgo), and leaves its Android as it is.
#
# This is the program inside the signed txupdate.zip on the stick's small partition. Whenever Android mounts a stick
# with that file, its own updater (txcz_ota) hands the package to Android's recovery without asking, and the recovery
# runs this as root (in the zip it is META-INF/com/google/android/update-binary). What it does, in this order:
#   1. Find the stick: switch the USB socket to host mode and mount the small partition.
#   2. Check the board: the device name rk3326_sgo, the board name "Rockchip rk3326 ai voice assistant evb v11 board",
#      the TXCZ board's fan line (/leds/Fan_h), and that the projector's own settings run the Wi-Fi pins at 1.8 V, as
#      our Linux will. Other boards are sold as HY300 too: if any of this is different, stop.
#   3. Look at what is in `recovery`. That has to be this projector's own Android recovery (an Android boot image with
#      a ramdisk) or our Linux image (its sha256 starts with @IMG_SHA_SHORT@). An older Linux image or anything else:
#      stop.
#   4. Save Android's recovery on the stick, as hy300-linux/stock-recovery-SERIAL.img. It is read twice, and its
#      sha256 is kept next to it.
#   5. Make sure that the next start is Android. The recovery wrote "boot-recovery" into the boot message (the first
#      32 bytes of `misc`) when it started: clear that and read it back. Then switch the package off by renaming it to
#      txupdate-pending.zip. If the power goes from here on, or the start fails, Android starts with nothing to run,
#      and puts its own recovery back.
#   6. Write our image (hy300-linux/linux-recovery.img, checked by sha256) into `recovery` and read it back. If it does
#      not match, write the saved copy back and stop.
#   7. Restart into `recovery`, once, through the chip's boot-mode register (hy300-linux/reboot-recovery). Android's own
#      `reboot recovery` would write the boot message again.
#
# The projector's bootloader then starts our kernel from `recovery`, with our device tree, and the startup script mounts
# the stick's Linux partition (HY300LINUX). The first thing it does with the stick is to write Android's recovery back
# from the saved copy (linux/initramfs/hy300-give-back). Once the desktop has run for 60 seconds, the package gets its
# name txupdate.zip back (/usr/local/sbin/hy300-stickboot-rearm). If Linux does not get that far, Android puts its
# recovery back by itself, some minutes after its next start (/vendor/bin/install-recovery.sh).
#
# Never touched: boot, super, vbmeta, dtbo, uboot, trust, the ID block, the partition table and userdata. Whenever this
# stops, it renames txupdate.zip to txupdate-stopped-*.zip, and hy300-linux/stickboot-last.log says why.
#
# The recovery gives three arguments: 1 = its interface version, 2 = the file descriptor that takes messages for the
# screen, 3 = the package's path. The variables that start with HY300_ are for the desk test (test-stickboot.sh) only.
IMG_SHA=@IMG_SHA@
IMG_SIZE=@IMG_SIZE@
HELPER_SHA=@HELPER_SHA@
BOARD_MODEL="Rockchip rk3326 ai voice assistant evb v11 board"
DT=${HY300_TEST_DT:-/proc/device-tree}
FD=${2:-1}
PKG=$3
LOG=/tmp/hy300-stickboot.log
MNT=""
DIR=""
say() { printf "ui_print %s\nui_print\n" "$*" >&"$FD"; echo "$(date +%T) $*" >> $LOG; }
keep_log() { [ -n "$DIR" ] && cp $LOG "$DIR/stickboot-last.log" 2>/dev/null; sync; }
retire() {
	[ -n "$MNT" ] && for z in txupdate.zip txupdate-pending.zip; do
		[ -f "$MNT/$z" ] && mv "$MNT/$z" "$MNT/txupdate-stopped-$(date +%Y%m%d-%H%M%S).zip"
	done
	sync
}
unmount_stick() { [ "$MNT" = /tmp/hy300stick ] && umount /tmp/hy300stick 2>/dev/null; sync; }
die() { say "STOPPED: $*"; retire; keep_log; unmount_stick; exit 1; }
sha() { sha256sum | cut -d' ' -f1; }
rec_sha() { dd if="$REC" bs=1048576 2>/dev/null | sha; }

say "HY300: boot Linux from this stick"

# --- the stick. It comes first, because from here on every stop renames txupdate.zip on it
probe() { ( echo probe > "$1/.hy300-w" ) 2>/dev/null && rm -f "$1/.hy300-w"; }
find_stick() {
	for m in /mnt/usb_storage /mnt/media_rw/*; do
		[ -f "$m/hy300-linux/linux-recovery.img" ] || continue
		probe "$m" || mount -o remount,rw "$m" 2>/dev/null
		probe "$m" && { echo "$m"; return 0; }
	done
	# In recovery the socket is a USB device (for adb); the stick needs host mode.
	for o in ${HY300_TEST_OTG:-/sys/devices/platform/*/*usb2-phy*/otg_mode}; do
		[ -w "$o" ] || continue
		echo "socket mode was $(cat "$o"), switching to host" >> $LOG
		echo host > "$o"
	done
	mkdir -p /tmp/hy300stick
	for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
		for dev in ${HY300_TEST_USB:-/dev/block/sd[a-z][0-9]* /dev/block/sd[a-z]}; do
			[ -e "$dev" ] || continue
			mount -t vfat -o rw "$dev" /tmp/hy300stick 2>/dev/null || continue
			[ -f /tmp/hy300stick/hy300-linux/linux-recovery.img ] && probe /tmp/hy300stick && { echo /tmp/hy300stick; return 0; }
			umount /tmp/hy300stick 2>/dev/null
		done
		sleep 2
	done
	return 1
}
MNT=$(find_stick) || { MNT=""; die "no USB stick with hy300-linux/linux-recovery.img found"; }
DIR="$MNT/hy300-linux"
say "stick at $MNT"

# --- the board: only the one that this image is built for
DEV=$(getprop ro.product.device); SER=$(getprop ro.serialno | tr -cd 'A-Za-z0-9'); [ -n "$SER" ] || SER=unknown
MODEL=$(tr -d '\000' < "$DT/model" 2>/dev/null)
say "device $DEV, board '$MODEL', serial $SER"
[ "$DEV" = rk3326_sgo ] || die "not the rk3326_sgo firmware this image is built for (device $DEV)"
[ "$MODEL" = "$BOARD_MODEL" ] && [ -d "$DT/leds/Fan_h" ] || die "not the HY300 TXCZ board this image is built for: its pins differ"
# Our Linux sets the Wi-Fi module's pins (the VCCIO1 group) to 1.8 V, because this board's own
# device tree says that group runs at 1.8 V. A wrong pin voltage can damage the processor, so
# check that this projector's own tree says so too: its io-domains entry vccio1-supply must point
# at a regulator of exactly 1800000 microvolts.
NOT18="this projector's own settings do not say its Wi-Fi pins run at 1.8 V: not the board this image is built for"
IOD="$DT/syscon@ff140000/io-domains"
V18=$(printf '\000\033\167\100' | sha)
[ "${#V18}" = 64 ] || die "cannot check this projector's Wi-Fi pin voltage (no sha256sum here?)"
[ -f "$IOD/vccio1-supply" ] || die "$NOT18"
IOST=$(tr -d '\000' < "$IOD/status" 2>/dev/null)
[ -z "$IOST" ] || [ "$IOST" = okay ] || [ "$IOST" = ok ] || die "$NOT18"
WANT=$(sha < "$IOD/vccio1-supply"); VCCIO1=""
for n in "$DT"/*/; do
	[ -f "${n}phandle" ] && [ "$(sha < "${n}phandle")" = "$WANT" ] || continue
	[ "$(sha < "${n}regulator-max-microvolt" 2>/dev/null)" = "$V18" ] &&
		[ "$(sha < "${n}regulator-min-microvolt" 2>/dev/null)" = "$V18" ] && VCCIO1=1.8
done
[ "$VCCIO1" = 1.8 ] || die "$NOT18"
say "Wi-Fi pins: 1.8 V in this projector's own settings"

# --- partitions and files, all checked before anything is written
BN=""
for d in ${HY300_TEST_BN:-/dev/block/by-name /dev/block/platform/*/by-name}; do [ -e "$d/recovery" ] && [ -e "$d/misc" ] && { BN=$d; break; }; done
[ -n "$BN" ] || die "no by-name links for recovery and misc"
REC=$(readlink -f "$BN/recovery"); MISC=$(readlink -f "$BN/misc")
if [ -n "$HY300_TEST" ]; then RSIZE=$(wc -c < "$REC"); else
	[ -b "$REC" ] && [ -b "$MISC" ] || die "recovery/misc are not block devices ($REC, $MISC)"
	RSIZE=$(blockdev --getsize64 "$REC")
fi
[ "$RSIZE" = "$IMG_SIZE" ] || die "recovery is $RSIZE bytes, expected $IMG_SIZE"
IMG="$DIR/linux-recovery.img"; STOCK="$DIR/stock-recovery-$SER.img"; HELPER="$DIR/reboot-recovery"
[ "$(wc -c < "$IMG")" = "$IMG_SIZE" ] && [ "$(sha < "$IMG")" = "$IMG_SHA" ] || die "linux-recovery.img on the stick is not the one this package was built for"
cp "$HELPER" /tmp/hy300-reboot-recovery 2>/dev/null && chmod 755 /tmp/hy300-reboot-recovery
[ "$(sha < /tmp/hy300-reboot-recovery)" = "$HELPER_SHA" ] || die "reboot-recovery on the stick is not the one this package was built for"
say "stick files checked (Linux image, restart helper)"

# --- make the next start Android, whatever happens from here on. The recovery wrote "boot-recovery" into misc when it
# started. If the power went during the write below with that still there, every later start would go to a half-written
# recovery. So first clear the message and read it back, then switch the package off (Linux switches it on again once
# its desktop is up). Android then starts with nothing to run, and puts its own recovery back.
make_safe() {
	dd if=/dev/zero of="$MISC" bs=32 count=1 conv=notrunc,fsync 2>/dev/null; sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
	# sha256 of 32 zero bytes
	[ "$(dd if="$MISC" bs=32 count=1 2>/dev/null | sha)" = 66687aadf862bd776c8fc18b8e9f8e20089714856ee233b3902a591d0d5f2925 ] || die "the boot message in misc did not clear"
	say "boot message cleared (checked)"
	[ -f "$MNT/txupdate.zip" ] && mv "$MNT/txupdate.zip" "$MNT/txupdate-pending.zip"
	sync
	[ -f "$MNT/txupdate.zip" ] && die "could not disarm txupdate.zip on the stick"
	say "package disarmed until Linux is up (txupdate-pending.zip)"
}

# --- recovery: Android's own is saved and then replaced by ours; ours stays as it is; anything else: stop
write_checked() {   # FILE, exactly as big as the partition: write it, then read it back
	[ -n "$HY300_KILL_WRITE" ] && { dd if="$1" of="$REC" bs=1048576 count=6 conv=notrunc 2>/dev/null; kill -9 $$; }   # desk test: the power goes
	dd if="$1" of="$REC" bs=1048576 conv=notrunc,fsync 2>/dev/null
	[ -n "$HY300_FAIL_WRITE" ] && [ ! -e /tmp/hy300-failed ] && { printf X | dd of="$REC" bs=1 seek=4096 conv=notrunc 2>/dev/null; [ "$HY300_FAIL_WRITE" = once ] && : > /tmp/hy300-failed; }
	sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
	[ "$(rec_sha)" = "$(sha < "$1")" ]
}
NOW=$(rec_sha)
if [ "$NOW" = "$IMG_SHA" ]; then
	say "our Linux is already in recovery"
	make_safe
else
	[ "$(dd if="$REC" bs=8 count=1 2>/dev/null)" = "ANDROID!" ] || die "recovery is not an Android boot image: refusing to touch it"
	# Our images have no ramdisk: bytes 16 to 19 are zero (this is the sha256 of four zero bytes). So that is an older
	# Linux from this project and not Android's own recovery, and it must not be saved as if it were.
	[ "$(dd if="$REC" bs=1 skip=16 count=4 2>/dev/null | sha)" != df3f619804a92fdb4057192dc43dd748ea778adc52bc498ce80524c014b81119 ] ||
		die "recovery holds a Linux image from another version: start Android once without the stick (it restores its own recovery), then try again"
	if [ -s "$STOCK" ] && [ "$(sha < "$STOCK")" = "$NOW" ]; then
		say "this projector's Android recovery is already saved on the stick (checked)"
		[ -s "$STOCK.sha256" ] || { echo "$NOW  $(basename "$STOCK")" > "$STOCK.sha256"; sync; }
	else
		say "saving this projector's Android recovery to the stick"
		dd if="$REC" of="$STOCK.tmp" bs=1048576 2>/dev/null || { rm -f "$STOCK.tmp"; die "could not save Android's recovery (stick full?)"; }
		sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null      # read the stick, not the memory
		a=$(sha < "$STOCK.tmp"); b=$(rec_sha)
		[ "$a" = "$NOW" ] && [ "$b" = "$NOW" ] || { rm -f "$STOCK.tmp"; die "the saved copy does not match two reads of recovery: not writing"; }
		mv "$STOCK.tmp" "$STOCK"; echo "$a  $(basename "$STOCK")" > "$STOCK.sha256"; sync
		say "saved and checked ($a)"
	fi
	make_safe
	say "writing Linux into recovery: do not switch off"
	if write_checked "$IMG"; then
		say "Linux written and read back: OK"
	else
		say "read-back MISMATCH: putting Android's recovery back"
		write_checked "$STOCK" && die "Linux write failed; Android's recovery restored and checked" || die "Linux write failed AND the restore did not check out: take the stick out and start Android normally; let it run for ten minutes: it repairs its recovery"
	fi
fi

# --- one restart into recovery, which is our Linux now
say "restarting into Linux (once). Stick out at the next power-on = Android."
keep_log; unmount_stick
${HY300_TEST:+echo would-run} /tmp/hy300-reboot-recovery --restart-now
[ -n "$HY300_TEST" ] && exit 0
die "the restart helper returned: not restarted. The recovery partition holds the Linux kernel now: let Android run for ten minutes without any stick, it repairs its recovery"
