#!/usr/bin/env bash
# Write the stick image to a USB stick and check it. For macOS and Linux.
#
#   scripts/write-stick.sh                    the image ./build-all.sh made; asks which stick
#   scripts/write-stick.sh IMAGE              another image (.img or .img.xz)
#   scripts/write-stick.sh IMAGE DISK         name the stick: disk4 on a Mac, sdb on Linux
#   scripts/write-stick.sh --check IMAGE DISK only compare a stick with an image; writes nothing
#
# EVERYTHING ON THE STICK IS ERASED. To make a mistake hard, the script only accepts a disk
# that the computer says is a USB or external, removable or ejectable disk of 7 GB to 300 GB,
# never the disk the computer runs from. It shows what it found and makes you type the disk's
# name before it writes. After writing it reads the stick back and compares it with the image
# (scripts/stickio.py), then ejects it.
#
# It needs python3, and your password once (sudo), because writing to a raw disk is
# not allowed otherwise. Run it in a terminal on the computer the stick is plugged into.
# balenaEtcher or Raspberry Pi Imager do the same job with a window and buttons.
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
		{ [ "$rm" = 1 ] || [ "$hotplug" = 1 ]; } && removable=yes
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
	for f in "$HERE/../out/hy300-usb-linux.img" "$HERE/../out/hy300-usb-linux.img.xz"; do
		[ -f "$f" ] && { IMAGE=$f; break; }
	done
	[ -n "$IMAGE" ] || die "no image given and none in out/ (run ./build-all.sh, or name an image)"
fi
[ -f "$IMAGE" ] || die "no such image: $IMAGE"
command -v python3 >/dev/null || die "needs python3"
[ "$CHECK" = 0 ] || [ -n "$DISK" ] || die "--check needs the image and the disk"
DISK=${DISK#/dev/}; case "$DISK" in rdisk*) DISK=${DISK#r};; esac

OS=$(uname -s)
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
# the disk the computer itself runs from must never be offered
system_disk() {
	case "$OS" in
	Darwin) diskutil info / 2>/dev/null | sed -n 's/^ *Part of Whole: *//p' | head -n 1;;
	Linux) lsblk -no PKNAME "$(findmnt -no SOURCE / 2>/dev/null)" 2>/dev/null | head -n 1;;
	esac
}
human() { awk -v b="$1" 'BEGIN { printf "%.1f GB", b / 1e9 }'; }
# why a disk is not acceptable, or nothing if it is
objection() {
	local f bytes usb removable
	f=$(facts "$1") || { echo "the computer knows no disk called $1"; return; }
	IFS='|' read -r bytes usb removable _ <<< "$f"
	[ "$1" != "$(system_disk)" ] || { echo "it is the disk this computer runs from"; return; }
	[ "$usb" = yes ] || { echo "it is not a writable USB disk"; return; }
	[ "$removable" = yes ] || { echo "it is not marked removable"; return; }
	[ "$bytes" -ge "$MIN" ] || { echo "it is smaller than 7 GB"; return; }
	[ "$bytes" -le "$MAX" ] || { echo "it is larger than 300 GB, which looks like a backup drive and not a stick"; return; }
}

if [ -z "$DISK" ]; then
	found=()
	for d in $(candidates); do [ -z "$(objection "$d")" ] && found+=("$d"); done
	[ ${#found[@]} -gt 0 ] || die "no USB stick found (7 GB to 300 GB, removable). Plug one in, or try another socket."
	echo "USB sticks found:"
	for d in "${found[@]}"; do IFS='|' read -r b _ _ n <<< "$(facts "$d")"; echo "  $d   $(human "$b")   $n"; done
	if [ ${#found[@]} = 1 ]; then DISK=${found[0]}; else
		printf 'Which one? '; read -r DISK; DISK=${DISK#/dev/}
		case " ${found[*]} " in *" $DISK "*) ;; *) die "$DISK is not in that list: nothing written";; esac
	fi
fi
why=$(objection "$DISK")
[ -z "$why" ] || die "refusing $DISK: $why. Nothing written."
IFS='|' read -r BYTES _ _ NAME <<< "$(facts "$DISK")"

case "$OS" in
Darwin) RAW="/dev/r$DISK";;
Linux) RAW="/dev/$DISK";;
test) RAW=$TEST;;
esac
SUDO=sudo; [ "$OS" = test ] && SUDO=""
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
	echo "Comparing $DISK ($(human "$BYTES"), $NAME) with $(basename "$IMAGE"). Nothing is written."
	[ -z "$SUDO" ] || sudo -v || die "needs your password (sudo) to read the raw disk"
	compare; rc=$?
	exit "$rc"
fi

SIZE=$(python3 "$IO" size "$IMAGE") || die "cannot read the image (is it a stick image?)"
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
[ -z "$SUDO" ] || sudo -v || die "needs your password (sudo) to write to the raw disk"
# Writing takes longer than sudo remembers a password for (five minutes on most computers), and
# the check afterwards needs sudo again. Keep it awake, so the password is asked for only once.
if [ -n "$SUDO" ]; then
	( while sleep 50; do sudo -n -v 2>/dev/null || exit 0; done ) >/dev/null 2>&1 &
	KEEP=$!; trap 'kill "$KEEP" 2>/dev/null' EXIT
fi

echo "Writing. This takes several minutes ..."
unmount
START=$(date +%s)
$SUDO python3 "$IO" write "$IMAGE" "$RAW" || die "THE WRITE FAILED. The stick is not usable as it is: try again, or try another stick."
sync
echo "Written in $(( $(date +%s) - START )) seconds. Reading it back to check ..."
sleep 2
compare; rc=$?
if [ "$rc" != 0 ]; then
	echo
	echo "The stick did NOT check out (see above). It is left plugged in."
	exit "$rc"
fi
case "$OS" in
Darwin) diskutil eject "$DISK" >/dev/null 2>&1 && echo "Ejected: take the stick out.";;
Linux) sync; { command -v udisksctl >/dev/null && udisksctl power-off -b "/dev/$DISK" >/dev/null 2>&1; } && echo "Powered off: take the stick out." || echo "Take the stick out.";;
esac
exit 0
