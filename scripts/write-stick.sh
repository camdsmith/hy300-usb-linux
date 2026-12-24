#!/usr/bin/env bash
# Write the stick image to a USB stick and check it. For macOS and Linux.
#
#   scripts/write-stick.sh                    the image ./build-all.sh made; asks which stick
#   scripts/write-stick.sh IMAGE              another image (.img or .img.gz)
#   scripts/write-stick.sh IMAGE DISK         name the stick: disk4 on a Mac, sdb on Linux
#   scripts/write-stick.sh --check IMAGE DISK only compare a stick with an image; writes nothing
#
# EVERYTHING ON THE STICK IS ERASED. To make a mistake hard, the script only accepts a disk
# that the computer says is a USB or external, removable or ejectable disk of 7 GB to 300 GB,
# and never one the computer is using itself: the disk it runs from, a live stick, a home folder.
# It shows what it found and makes you type the disk's name before it writes. After writing it
# reads the stick back and compares it with the image (scripts/stickio.py), then ejects it.
#
# One thing on a used stick is kept: the copy of your projector's own Android recovery that the
# first start saved there (hy300-linux/stock-recovery-SERIAL.img). It can be the only copy there
# is, and the way back to Android needs it. The script copies it to ~/hy300-saved-recovery
# (HY300_KEEP_DIR names another folder) before it writes, and puts it back on the stick after.
# --check is for a stick that has just been written. Linux writes to the stick at every start, so
# one that has been started in a projector always differs from the image, with nothing wrong.
#
# It needs python3, and your password once (sudo), because writing to a raw disk is
# not allowed otherwise. Run it in a terminal on the computer the stick is plugged into.
# Raspberry Pi Imager and balenaEtcher do the same job with a window and buttons.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
IO="$HERE/stickio.py"
MIN=$((7 * 1000 * 1000 * 1000)); MAX=$((300 * 1000 * 1000 * 1000))
die() { echo "write-stick: $*" >&2; exit 1; }
usage() { sed -n '2,7p' "${BASH_SOURCE[0]}" | cut -c3-; exit 2; }

# What the text of `diskutil info` (on stdin) says about a disk, in the form facts() gives.
# Each label is matched only at the start of its line: "Whole:" must not also match
# "Part of Whole:", which made the first version turn every real stick away.
mac_field() { echo "$MACINFO" | sed -n "s|^ *$1: *||p" | head -n 1; }
mac_facts() {
	local bytes usb=no removable=no
	MACINFO=$(cat)
	bytes=$(echo "$MACINFO" | sed -n 's/^ *Disk Size:.*(\([0-9]*\) Bytes).*/\1/p' | head -n 1)
	{ [ "$(mac_field 'Device Location')" = External ] && [ "$(mac_field Protocol)" = USB ]; } && usb=yes
	case "$(mac_field 'Removable Media')" in Removable*) removable=yes;; esac
	[ "$(mac_field Ejectable)" = Yes ] && removable=yes
	{ [ "$(mac_field Whole)" = Yes ] && [ "$(mac_field Virtual)" != Yes ] && [ "$(mac_field 'Media Read-Only')" != Yes ]; } || usb=no
	echo "${bytes:-0}|$usb|$removable|$(mac_field 'Device / Media Name')"
}
# The same from one line of `lsblk -dnb -o SIZE,RM,HOTPLUG,TRAN,TYPE,RO` (on stdin), without the
# name. A disk with no transport (a loop device, an SD card slot) has one word fewer on its
# line, so the words are counted before they are trusted.
linux_facts() {
	local size rm hotplug tran type ro rest usb=no removable=no
	read -r size rm hotplug tran type ro rest || true
	if [ -n "${ro:-}" ] && [ -z "${rest:-}" ]; then
		{ [ "$tran" = usb ] && [ "$type" = disk ] && [ "$ro" = 0 ]; } && usb=yes
		[ "$rm" = 1 ] && removable=yes       # not HOTPLUG: that says yes to every USB disk, a backup drive too
	fi
	echo "${size:-0}|$usb|$removable"
}
# for the desk test: read `diskutil info` text, or an lsblk line, on stdin, print what is made of
# it, and stop
[ "${HY300_STICK_TEST_MACINFO:-}" = 1 ] && { mac_facts; exit 0; }
[ "${HY300_STICK_TEST_LSBLK:-}" = 1 ] && { linux_facts; exit 0; }

CHECK=0
[ "${1:-}" = --check ] && { CHECK=1; shift; }
case "${1:-}" in -h|--help) usage;; -*) usage;; esac
IMAGE=${1:-}; DISK=${2:-}
[ $# -le 2 ] || usage
if [ -z "$IMAGE" ]; then
	for f in "$HERE/../out/hy300-usb-linux.img" "$HERE/../out/hy300-usb-linux.img.gz"; do
		[ -f "$f" ] && { IMAGE=$f; break; }
	done
	[ -n "$IMAGE" ] || die "no image given and none in out/ (run ./build-all.sh, or name an image)"
fi
[ -f "$IMAGE" ] || die "no such image: $IMAGE"
command -v python3 >/dev/null || die "needs python3"
[ "$CHECK" = 0 ] || [ -n "$DISK" ] || die "--check needs the image and the disk"
DISK=${DISK#/dev/}; case "$DISK" in rdisk*) DISK=${DISK#r};; esac

OS=$(uname -s)
# a stick named another way (/dev/disk/by-id/...): from here on by its short name, like sdb
case "$OS:$DISK" in Linux:*/*) DISK=$(basename "$(readlink -f "/dev/$DISK")");; esac
# For the desk test (scripts/test-write-stick.sh): HY300_STICK_TEST_FILE names an ordinary file
# that stands in for the stick. Nothing is asked of sudo, diskutil or lsblk then.
TEST=${HY300_STICK_TEST_FILE:-}
if [ -n "$TEST" ]; then OS=test; DISK=${DISK:-teststick}; MIN=0; fi

# --- what the computer says about a disk: "BYTES|usb or not|removable or not|whole disk or not|NAME" ---
facts() {
	case "$OS" in
	Darwin)
		local i; i=$(diskutil info "$1" 2>/dev/null) || return 1
		echo "$i" | mac_facts
		;;
	Linux)
		local l; l=$(lsblk -dnb -o SIZE,RM,HOTPLUG,TRAN,TYPE,RO "/dev/$1" 2>/dev/null) || return 1
		echo "$(echo "$l" | linux_facts)|$(lsblk -dn -o VENDOR,MODEL "/dev/$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//')"
		;;
	test)
		echo "$(wc -c < "$TEST" | tr -d ' ')|yes|yes|test file"
		;;
	*) die "this script knows macOS and Linux, not $OS";;
	esac
}
candidates() {
	case "$OS" in
	Darwin) diskutil list external physical 2>/dev/null | sed -n 's|^/dev/\(disk[0-9]*\).*|\1|p';;
	Linux) lsblk -dn -o NAME,TYPE 2>/dev/null | awk '$2 == "disk" { print $1 }';;
	test) echo teststick;;
	esac
}
# Why the computer itself needs this disk, or nothing. It must never be offered, whatever it is
# running from: an ordinary disk, a live stick, an encrypted disk.
in_use() {
	local m
	case "$OS" in
	Darwin)
		# the system is on a made-up disk ("Part of Whole"); the real one is its "Physical Store"
		diskutil info / 2>/dev/null | sed -n -e 's/^ *Part of Whole: *\(disk[0-9]*\).*/\1/p' -e 's/^ *APFS Physical Store: *\(disk[0-9]*\).*/\1/p' |
			grep -qx "$1" && echo "it is the disk this computer runs from"
		;;
	Linux)
		# everything mounted from the disk or from anything on it, except where a desktop or a person
		# puts a USB stick
		m=$(lsblk -nro MOUNTPOINT "/dev/$1" 2>/dev/null | grep -v '^$' | grep -vE '^(/media|/run/media|/mnt)(/|$)' | head -n 1)
		[ -z "$m" ] || echo "this computer is using it (mounted at $m)"
		;;
	esac
}
human() { awk -v b="$1" 'BEGIN { printf "%.1f GB", b / 1e9 }'; }
# why a disk is not acceptable, or nothing if it is
objection() {
	local f bytes usb removable used
	f=$(facts "$1") || { echo "the computer knows no disk called $1"; return; }
	IFS='|' read -r bytes usb removable _ <<< "$f"
	used=$(in_use "$1"); [ -z "$used" ] || { echo "$used"; return; }
	[ "$usb" = yes ] || { echo "it is not a writable USB disk"; return; }
	[ "$removable" = yes ] || { echo "it is not marked removable (a backup drive, or one of the fast sticks: write those with Raspberry Pi Imager or balenaEtcher)"; return; }
	[ "$bytes" -ge "$MIN" ] || { echo "it is smaller than 7 GB"; return; }
	[ "$bytes" -le "$MAX" ] || { echo "it is larger than 300 GB, which looks like a backup drive and not a stick"; return; }
}

if [ -z "$DISK" ]; then
	found=()
	for d in $(candidates); do [ -z "$(objection "$d")" ] && found+=("$d"); done
	[ ${#found[@]} -gt 0 ] || die "no USB stick found (7 GB to 300 GB, marked removable). Plug one in, or try another socket. Some fast sticks are not marked removable: write those with Raspberry Pi Imager or balenaEtcher."
	echo "USB sticks found:"
	for d in "${found[@]}"; do f=$(facts "$d"); IFS='|' read -r b _ _ n <<< "$f"; echo "  $d   $(human "$b")   $n"; done
	if [ ${#found[@]} = 1 ]; then DISK=${found[0]}; else
		printf 'Which one? '; read -r DISK; DISK=${DISK#/dev/}
		case " ${found[*]} " in *" $DISK "*) ;; *) die "$DISK is not in that list: nothing written";; esac
	fi
fi
why=$(objection "$DISK")
[ -z "$why" ] || die "refusing $DISK: $why. Nothing written."
f=$(facts "$DISK"); IFS='|' read -r BYTES _ _ NAME <<< "$f"

case "$OS" in
Darwin) RAW="/dev/r$DISK";;
Linux) RAW="/dev/$DISK";;
test) RAW=$TEST;;
esac
SUDO=sudo; [ "$OS" = test ] && SUDO=""
# ask for the password now, unless this computer does not want one ("sudo -v" may ask even then)
may() { [ -z "$SUDO" ] || sudo -n true 2>/dev/null || sudo -v; }

# --- the saved Android recovery on a used stick: keep it, and put it back after the write ---
SAVED_DIR=${HY300_KEEP_DIR:-$HOME/hy300-saved-recovery}
TESTFAT=${HY300_STICK_TEST_FAT:-}     # desk test: a folder that stands in for the first partition
KEPT=""                               # names of the files to put back
FATTMP=""                             # Linux: where this script mounted the first partition
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
part1() {
	case "$OS" in
	Darwin) echo "${DISK}s1";;
	Linux) case "$DISK" in *[0-9]) echo "${DISK}p1";; *) echo "${DISK}1";; esac;;
	esac
}
fat_label() {
	case "$OS" in
	Darwin) diskutil info "$(part1)" 2>/dev/null | sed -n 's/^ *Volume Name: *//p' | head -n 1;;
	Linux) lsblk -dno LABEL "/dev/$(part1)" 2>/dev/null | head -n 1;;
	esac
}
# fat_where: the folder the first partition is mounted at, or nothing
fat_where() {
	case "$OS" in
	test) [ -n "$TESTFAT" ] && [ -d "$TESTFAT" ] && echo "$TESTFAT";;
	Darwin) diskutil info "$(part1)" 2>/dev/null | sed -n 's/^ *Mount Point: *//p' | head -n 1;;
	Linux) lsblk -dno MOUNTPOINT "/dev/$(part1)" 2>/dev/null | head -n 1;;
	esac
}
# fat_open ro|rw: mount the first partition if it is not mounted; the folder ends up in FATDIR
fat_open() {
	FATDIR=$(fat_where)
	if [ -z "$FATDIR" ]; then
		case "$OS" in
		Darwin) diskutil mount "$(part1)" >/dev/null 2>&1;;
		Linux)
			[ -b "/dev/$(part1)" ] || return 1
			FATTMP=$(mktemp -d) || return 1
			$SUDO mount -o "$1,uid=$(id -u),gid=$(id -g)" "/dev/$(part1)" "$FATTMP" 2>/dev/null ||
				$SUDO mount -o "$1" "/dev/$(part1)" "$FATTMP" 2>/dev/null || { rmdir "$FATTMP"; FATTMP=""; return 1; }
			;;
		esac
		FATDIR=$(fat_where)
	fi
	[ -n "$FATDIR" ] && [ -d "$FATDIR" ]
}
fat_close() {
	case "$OS" in
	Darwin) diskutil unmount "$(part1)" >/dev/null 2>&1;;
	Linux) [ -n "$FATTMP" ] && { $SUDO umount "$FATTMP" 2>/dev/null; rmdir "$FATTMP" 2>/dev/null; FATTMP=""; };;
	esac
	return 0
}
keep_saved() {
	[ "${HY300_STICK_NO_KEEP:-}" = 1 ] && return 0
	local f n got want
	if ! fat_open ro; then
		[ "$(fat_label)" = HY300STICK ] &&
			die "this is an HY300 stick, but its first partition cannot be read to look for a saved Android recovery. Nothing written. (HY300_STICK_NO_KEEP=1 writes anyway.)"
		return 0
	fi
	# A folder that cannot be listed must not pass for "no saved file" (a Mac does this to a
	# terminal program that has not been allowed to read removable volumes).
	ls "$FATDIR" >/dev/null 2>&1 && { [ ! -e "$FATDIR/hy300-linux" ] || ls "$FATDIR/hy300-linux" >/dev/null 2>&1; } ||
		die "the stick's first partition is mounted at $FATDIR, but this terminal is not allowed to read it, so a saved Android recovery on it could not be kept. Nothing written. On a Mac: System Settings, Privacy & Security, Files and Folders, and allow your terminal program Removable Volumes. (HY300_STICK_NO_KEEP=1 writes anyway.)"
	for f in "$FATDIR"/hy300-linux/stock-recovery-*.img; do
		[ -f "$f" ] || continue
		n=$(basename "$f")
		case "$n" in *[!A-Za-z0-9._-]*) continue;; esac
		echo "This stick holds $n, a saved copy of a projector's own Android recovery. Keeping it ..."
		got=$(sha "$f"); want=""
		[ -f "$f.sha256" ] && want=$(cut -d' ' -f1 "$f.sha256")
		{ [ -z "$want" ] || [ "$got" = "$want" ]; } ||
			die "$n on the stick fails its own checksum. It may be your only copy, so nothing is written: sort that out first. (HY300_STICK_NO_KEEP=1 writes anyway.)"
		mkdir -p "$SAVED_DIR" || die "cannot make $SAVED_DIR. Nothing written."
		if [ -f "$SAVED_DIR/$n" ]; then
			[ "$(sha "$SAVED_DIR/$n")" = "$got" ] ||
				die "a different file called $n is already in $SAVED_DIR. Move it away first. Nothing written."
		else
			{ cp "$f" "$SAVED_DIR/$n.part" && mv "$SAVED_DIR/$n.part" "$SAVED_DIR/$n"; } || die "could not copy $n off the stick. Nothing written."
			[ "$(sha "$SAVED_DIR/$n")" = "$got" ] || die "the copy of $n does not match the one on the stick. Nothing written."
		fi
		echo "$got  $n" > "$SAVED_DIR/$n.sha256"
		KEPT="$KEPT $n"
		echo "  a copy is in $SAVED_DIR"
	done
	fat_close
}
# after a good write: 0 = put back (or nothing to put back), 7 = could not
restore_saved() {
	[ -n "$KEPT" ] || return 0
	local n
	sleep 2
	[ "$OS" = Linux ] && $SUDO blockdev --rereadpt "/dev/$DISK" 2>/dev/null     # the partition table is new
	fat_open rw && mkdir -p "$FATDIR/hy300-linux" 2>/dev/null || return 7
	for n in $KEPT; do
		{ cp "$SAVED_DIR/$n" "$FATDIR/hy300-linux/$n" && cp "$SAVED_DIR/$n.sha256" "$FATDIR/hy300-linux/$n.sha256"; } || return 7
	done
	sync
	fat_close; sleep 1
	fat_open ro || return 7                  # read it back from the stick, not from memory
	for n in $KEPT; do
		[ "$(sha "$FATDIR/hy300-linux/$n")" = "$(cut -d' ' -f1 "$SAVED_DIR/$n.sha256")" ] || return 7
		echo "Put back on the stick: $n. A copy stays in $SAVED_DIR."
	done
	fat_close
}

unmount() {
	case "$OS" in
	Darwin) diskutil unmountDisk "$DISK" >/dev/null 2>&1;;
	Linux) for p in $(lsblk -ln -o NAME "/dev/$DISK" | tail -n +2); do $SUDO umount "/dev/$p" 2>/dev/null; done;;
	esac
	return 0
}
compare() {
	unmount
	$SUDO python3 "$IO" compare "$IMAGE" "$RAW"
}

if [ "$CHECK" = 1 ]; then
	python3 "$IO" size "$IMAGE" > /dev/null || die "cannot read the image"
	echo "Comparing $DISK ($(human "$BYTES"), $NAME) with $(basename "$IMAGE"). Nothing is written."
	may || die "needs your password (sudo) to read the raw disk"
	compare; rc=$?
	exit "$rc"
fi

SIZE=$(python3 "$IO" size "$IMAGE") || die "cannot read the image"
[ "$SIZE" -le "$BYTES" ] || die "the image is $(human "$SIZE") and $DISK holds $(human "$BYTES"): the stick is too small. Nothing written."
echo
echo "Image:  $(basename "$IMAGE") ($(human "$SIZE"))"
echo "Stick:  $DISK   $(human "$BYTES")   $NAME"
case "$OS" in
Darwin) diskutil list "$DISK" | sed -n '3,$p' | sed 's/^/        /';;
Linux) lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT "/dev/$DISK" | sed 's/^/        /';;
esac
echo
echo "EVERYTHING ON $DISK WILL BE ERASED."
if [ "${HY300_STICK_YES:-}" = "$DISK" ]; then
	echo "(confirmed by HY300_STICK_YES=$DISK)"
else
	# A wrong answer is asked again, twice: people type a password or "yes" here. What was typed
	# is never shown back or kept, in case it was a password.
	tries=0
	while :; do
		printf 'Type the disk name (%s) and press Enter to go ahead, or only Enter to stop: ' "$DISK"
		answer=""; read -r answer || true
		[ "$answer" = "$DISK" ] && break
		tries=$((tries + 1))
		case "$answer" in ""|n|N|no|No|NO|q|quit|stop) echo; die "stopped: nothing written";; esac
		[ "$tries" -lt 3 ] || { echo; die "stopped after three wrong answers: nothing written"; }
		echo "That was not the disk's name. This question wants the word $DISK, not a password and not yes."
	done
fi
may || die "needs your password (sudo) to write to the raw disk"
# Writing takes longer than sudo remembers a password for (five minutes on most computers), and
# the check afterwards needs sudo again. Keep it awake, so the password is asked for only once.
AWAKE=""
if [ -n "$SUDO" ]; then
	( while sleep 50; do sudo -n -v 2>/dev/null || exit 0; done ) >/dev/null 2>&1 &
	AWAKE=$!
fi
trap '[ -n "$AWAKE" ] && kill "$AWAKE" 2>/dev/null; [ -n "$FATTMP" ] && fat_close' EXIT

keep_saved
echo "Writing. This takes several minutes ..."
unmount
START=$(date +%s)
$SUDO python3 "$IO" write "$IMAGE" "$RAW"; rc=$?
SAFE=${KEPT:+ The saved Android recovery is safe in $SAVED_DIR.}
[ "$rc" != 3 ] || die "stopped: nothing written"           # it was still in use: see the line above
[ "$rc" != 4 ] || die "THE IMAGE FILE IS DAMAGED, not the stick: download it (or build it) again. The stick is only half written.$SAFE"
CHECKED=0; case "$rc" in 0|5|6) CHECKED=1;; 8) rc=0;; esac      # (8: written. On Linux it has been compared already.)
[ "$rc" = 0 ] || [ "$CHECKED" = 1 ] || die "THE WRITE FAILED. The stick is not usable as it is: try again, or try another stick.$SAFE"
# the desk test's stand-in for the erasing; HY300_STICK_TEST_FAT_GONE=1: and the partition cannot be opened after
[ "$OS" = test ] && [ -n "$TESTFAT" ] && rm -rf "$TESTFAT/hy300-linux" && [ "${HY300_STICK_TEST_FAT_GONE:-}" = 1 ] && rm -rf "$TESTFAT"
sync
if [ "$CHECKED" = 1 ]; then
	echo "Written and read back in $(( $(date +%s) - START )) seconds."
else
	echo "Written in $(( $(date +%s) - START )) seconds. Reading it back to check ..."
	sleep 2
	compare; rc=$?
fi
if [ "$rc" != 0 ]; then
	echo
	echo "The stick did NOT check out (see above). It is left plugged in."
	[ -z "$KEPT" ] || echo "The saved Android recovery is safe in $SAVED_DIR; it goes back on when a write succeeds."
	exit "$rc"
fi
if ! restore_saved; then
	fat_close
	echo
	echo "The stick is written and good, BUT the saved Android recovery could not be put back on it."
	echo "It is safe in $SAVED_DIR. Copy these into the hy300-linux folder of the stick's first"
	echo "partition by hand:$(for n in $KEPT; do printf ' %s %s.sha256' "$n" "$n"; done)"
	echo "The stick is left plugged in."
	exit 7
fi
case "$OS" in
Darwin) diskutil eject "$DISK" >/dev/null 2>&1 && echo "Ejected: take the stick out.";;
Linux) unmount; sync; { command -v udisksctl >/dev/null && udisksctl power-off -b "/dev/$DISK" >/dev/null 2>&1; } && echo "Powered off: take the stick out." || echo "Take the stick out.";;
esac
exit 0
