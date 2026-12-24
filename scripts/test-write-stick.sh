#!/usr/bin/env bash
# Desk test of scripts/write-stick.sh, scripts/stickio.py and scripts/wifi-settings.sh.
# No USB stick and no password needed: an ordinary file stands in for the stick
# (HY300_STICK_TEST_FILE), and a few megabytes of made-up data stand in for the image.
# Sections L and M read saved copies of what a Mac and a Linux computer said about a real stick.
# What the test cannot do is ask a real computer about a real disk; see the README for what was
# tried by hand.
#   scripts/test-write-stick.sh
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok() { if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1)); else echo "  FAIL $1"; fail=$((fail + 1)); fi; }

# a stand-in image: partition table, partition 1 at sector 2048 (2 MiB), partition 2 after it (3 MiB)
python3 - "$T/image.img" <<'PY'
import os, struct, sys
mib = 1 << 20
img = bytearray(os.urandom(6 * mib))
img[:mib] = bytes(mib)
def entry(start, count, kind):
    return struct.pack("<B3sB3sII", 0, b"\0\0\0", kind, b"\0\0\0", start, count)
img[446:462] = entry(2048, 4096, 0x0c)
img[462:478] = entry(6144, 6144, 0x83)
img[510:512] = b"\x55\xaa"
open(sys.argv[1], "wb").write(img)
PY
xz -k -1 "$T/image.img" 2>/dev/null || python3 -c 'import lzma,sys; open(sys.argv[1]+".xz","wb").write(lzma.compress(open(sys.argv[1],"rb").read()))' "$T/image.img"
IMG=$T/image.img
stick() { head -c $((${1:-8} * 1048576)) /dev/zero > "$T/stick"; }
same() { head -c "$(wc -c < "$IMG" | tr -d ' ')" "$T/stick" | cmp -s - "$IMG"; }
poke() { printf 'XX' | dd of="$T/stick" bs=1 seek="$1" conv=notrunc 2>/dev/null; }
# run [arguments]: the answer typed at the "type the disk name" question is $ANSWER
ANSWER=teststick; RC=0
run() { HY300_STICK_TEST_FILE=$T/stick "$HERE/write-stick.sh" "$@" > "$T/out" 2>&1 <<< "$ANSWER"; RC=$?; }

echo "A. write and check"
stick; run "$IMG"
ok "exit 0" '[ $RC = 0 ]'
ok "the stick holds the image" same
ok "says it matches exactly" 'grep -q "matches the image exactly" $T/out'

echo "B. the same from the .xz image"
stick; run "$IMG.xz"
ok "exit 0 and the stick holds the image" '[ $RC = 0 ] && same'

SIZE=$(wc -c < "$IMG" | tr -d ' ')
ok "the .xz image's size is read from the end of the file" '[ "$(python3 "$HERE/stickio.py" size "$IMG.xz")" = "$SIZE" ]'
python3 - "$IMG" "$T/two.img.xz" "$T/padded.img.xz" <<'PY'
import lzma, sys
data = open(sys.argv[1], "rb").read()
half = len(data) // 2 + 4096
a, b = lzma.compress(data[:half]), lzma.compress(data[half:], preset=1)
open(sys.argv[2], "wb").write(a + b)                # two packed parts joined
open(sys.argv[3], "wb").write(a + bytes(8) + b)     # the same with padding between the two
open(sys.argv[3] + ".end.xz", "wb").write(a + b + bytes(4))   # and with padding after the last
PY
ok "and from an .xz made of two parts joined together" '[ "$(python3 "$HERE/stickio.py" size "$T/two.img.xz")" = "$SIZE" ]'
stick; run "$T/two.img.xz"
ok "which also writes whole" '[ $RC = 0 ] && same'
stick; run "$T/padded.img.xz"
ok "two parts with padding between them: refused, nothing written" '[ $RC = 1 ] && grep -q "has padding" $T/out && [ "$(tr -d "\000" < $T/stick | wc -c)" -eq 0 ]'
stick; run "$T/padded.img.xz.end.xz"
ok "padding after the last part: refused, nothing written" '[ $RC = 1 ] && grep -q "has padding" $T/out && [ "$(tr -d "\000" < $T/stick | wc -c)" -eq 0 ]'
head -c $((SIZE / 2)) "$IMG.xz" > "$T/cut.img.xz"
python3 "$HERE/stickio.py" size "$T/cut.img.xz" > "$T/out" 2>&1; RC=$?
ok "an .xz file cut short gives an error, not a size, and says what to do" '[ $RC != 0 ] && grep -q "Download it" $T/out && ! grep -q Traceback $T/out'
for bad in empty few page; do
	case $bad in empty) : > "$T/odd.img.xz";; few) printf abc > "$T/odd.img.xz";; page) echo '<!DOCTYPE html><html>Not found</html>' > "$T/odd.img.xz";; esac
	python3 "$HERE/stickio.py" size "$T/odd.img.xz" > "$T/out" 2>&1; RC=$?
	ok "a file that is no .xz at all ($bad): says to download it again" '[ $RC != 0 ] && grep -q "Download it" $T/out && ! grep -q Traceback $T/out'
done
cp "$IMG.xz" "$T/bad.img.xz"; printf 'XXXX' | dd of="$T/bad.img.xz" bs=1 seek=$(( $(wc -c < "$IMG.xz") / 2 )) conv=notrunc 2>/dev/null
stick; run "$T/bad.img.xz"
ok "an .xz file damaged in the middle: says it is the file, not the stick" '[ $RC = 1 ] && grep -q "THE IMAGE FILE IS DAMAGED" $T/out && ! grep -q "try another stick" $T/out'

head -c $((SIZE / 2)) "$IMG" > "$T/half.img"; stick; run "$T/half.img"
ok "an unpacked image cut to half its size: refused, nothing written" '[ $RC = 1 ] && grep -q "cut short" $T/out && [ "$(tr -d "\000" < $T/stick | wc -c)" -eq 0 ]'

cp "$IMG" "$T/stick"; run --check "$T/half.img" teststick
ok "and the check does not call a stick good against it" '[ $RC = 1 ] && grep -q "cut short" $T/out'
stick; python3 "$HERE/stickio.py" write "$IMG" "$T/stick" > "$T/out" 2>&1; RC=$?
ok "written without a comparison: the exit status says so" '[ $RC = 8 ] && same'
python3 - "$HERE" "$IMG" "$T/stick" > "$T/out" 2>&1 <<'PY'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import stickio
with open(sys.argv[3], "r+b") as f:
    f.seek(3000 * 512); f.write(b"bad")
print(stickio.cmd_compare(sys.argv[2], sys.argv[3]), stickio.cmd_compare(sys.argv[2], sys.argv[3], fat_allowed=0))
PY
ok "one wrong sector in the small partition: fine once a computer had the stick, a bad write before that" 'tail -1 $T/out | grep -qx "0 5"'

echo "C. the wrong name typed at the question"
stick; ANSWER=no run "$IMG"
ok "stopped, nothing written" '[ $RC = 1 ] && grep -q "nothing written" $T/out && ! same'
stick; ANSWER=$'yes\nhunter2\nteststick' run "$IMG"
ok "two wrong answers and then the name: asked again, then written" '[ $RC = 0 ] && same && [ "$(grep -c "not the disk" $T/out)" = 2 ]'
ok "a wrong answer is not shown back" '! grep -q hunter2 $T/out'
stick; ANSWER=$'yes\nyes\nyes\nteststick' run "$IMG"
ok "three wrong answers: stopped, nothing written" '[ $RC = 1 ] && grep -q "three wrong answers" $T/out && ! same'

echo "D. a stick too small for the image"
stick 4; run "$IMG"
ok "refused, nothing written" '[ $RC = 1 ] && grep -q "too small" $T/out && [ "$(tr -d "\000" < $T/stick | wc -c)" -eq 0 ]'

echo "E. a file that is not a stick image"
stick; head -c 3000000 /dev/urandom > "$T/junk.img"; run "$T/junk.img"
ok "refused, nothing written" '[ $RC = 1 ] && grep -q "not a stick image" $T/out && [ "$(tr -d "\000" < $T/stick | wc -c)" -eq 0 ]'

echo "F. check only: a good stick"
stick; run "$IMG"; run --check "$IMG" teststick
ok "exit 0, exact match" '[ $RC = 0 ] && grep -q "matches the image exactly" $T/out'

echo "G. check only: three changed sectors in partition 1 (what a Mac does when it mounts the stick)"
poke $((2048 * 512 + 3)); poke $((2060 * 512)); poke $((3000 * 512 + 100)); run --check "$IMG" teststick
ok "still good, and says why" '[ $RC = 0 ] && grep -q "3 of 4096 sectors differ" $T/out && grep -q "bookkeeping" $T/out'

python3 - "$T/stick" <<'PY'
import sys
with open(sys.argv[1], "r+b") as f:        # 300 more changed sectors in partition 1: a used stick
    for n in range(300):
        f.seek((2100 + n) * 512); f.write(b"used")
PY
run --check "$IMG" teststick
ok "many changed sectors in partition 1 only: not a fresh copy, and says what that means" '[ $RC = 5 ] && grep -q "NOT A FRESH COPY" $T/out && grep -q "used in a projector" $T/out'

echo "H. check only: one changed byte in partition 2"
poke $((7000 * 512 + 9)); run --check "$IMG" teststick
ok "not good, exit 5" '[ $RC = 5 ] && grep -q "NOT GOOD" $T/out && grep -q "partition 2 (the Linux system): DIFFERS" $T/out'

echo "I. check only: one changed byte in the partition table"
stick; run "$IMG"; poke 450; run --check "$IMG" teststick
ok "not good, exit 5" '[ $RC = 5 ] && grep -q "partition table (first megabyte): DIFFERS" $T/out'

echo "J. check only: a stick that stops early"
stick; run "$IMG"; head -c 5000000 "$T/stick" > "$T/s2" && mv "$T/s2" "$T/stick"; run --check "$IMG" teststick
ok "not checked to the end, exit 6" '[ $RC = 6 ] && grep -q "NOT CHECKED TO THE END" $T/out'

echo "K. Wi-Fi settings file"
W=$T/wifi/home.conf
printf 'IEEE\npassword\npassword\n' | "$HERE/wifi-settings.sh" "$W" > "$T/out" 2>&1; RC=$?
ok "saved, readable by the owner only" '[ $RC = 0 ] && [ "$(stat -c %a "$W" 2>/dev/null || stat -f %Lp "$W")" = 600 ]'
ok "the key is the standard one for that name and password" 'grep -q "psk=f42c6fc52df0ebef9ebb4b90b38a5f902e83fe1b135a70e23aed762e9710a12e" "$W" && grep -q "ssid=49454545" "$W"'
ok "the password itself is not in the file" '! grep -q password "$W"'
printf 'IEEE\npassword\npasswerd\nlongenough\nlongenough\n' | "$HERE/wifi-settings.sh" "$T/wifi/two.conf" > "$T/out" 2>&1; RC=$?
ok "asks again when the two passwords differ" '[ $RC = 0 ] && grep -q "did not match" $T/out && [ -f $T/wifi/two.conf ]'
printf 'IEEE\nshort\nshort\n' | "$HERE/wifi-settings.sh" "$T/wifi/bad.conf" > "$T/out" 2>&1; RC=$?
ok "a password under 8 characters saves nothing" '[ $RC = 1 ] && [ ! -e $T/wifi/bad.conf ] && [ ! -e $T/wifi/bad.conf.new ]'
if git -C "$HERE" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
	printf 'IEEE\npassword\npassword\n' | "$HERE/wifi-settings.sh" "$HERE/wifi-test.conf" > "$T/out" 2>&1; RC=$?
	ok "refuses a place inside the repository that git would pick up" '[ $RC = 1 ] && [ ! -e "$HERE/wifi-test.conf" ] && grep -q "inside a git repository" $T/out'
fi

echo "N. a used stick that holds a saved Android recovery"
FAT=$T/fat; KEEPD=$T/keep; R=stock-recovery-abc123.img
usedstick() {   # a stand-in first partition holding the saved file and its checksum, and an empty keep folder
	rm -rf "$FAT" "$KEEPD"; mkdir -p "$FAT/hy300-linux"
	head -c 300000 /dev/urandom > "$FAT/hy300-linux/$R"
	echo "$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$FAT/hy300-linux/$R")  $R" > "$FAT/hy300-linux/$R.sha256"
	cp "$FAT/hy300-linux/$R" "$T/orig"
}
runused() { export HY300_STICK_TEST_FAT=$FAT HY300_KEEP_DIR=$KEEPD; run "$@"; unset HY300_STICK_TEST_FAT HY300_KEEP_DIR; }
stick; usedstick; runused "$IMG"
ok "written, and the saved file is back on the stick, unchanged" '[ $RC = 0 ] && same && cmp -s "$T/orig" "$FAT/hy300-linux/$R" && [ -f "$FAT/hy300-linux/$R.sha256" ]'
ok "a copy stays on the computer" 'cmp -s "$T/orig" "$KEEPD/$R" && grep -q "Put back on the stick" $T/out'
stick; runused "$IMG"
ok "the same again, with that copy already on the computer" '[ $RC = 0 ] && cmp -s "$T/orig" "$FAT/hy300-linux/$R"'
stick; usedstick; echo "0000  $R" > "$FAT/hy300-linux/$R.sha256"; runused "$IMG"
ok "a saved file that fails its checksum: stopped, nothing written" '[ $RC = 1 ] && grep -q "fails its own checksum" $T/out && [ "$(tr -d "\000" < $T/stick | wc -c)" -eq 0 ] && cmp -s "$T/orig" "$FAT/hy300-linux/$R"'
stick; usedstick; mkdir -p "$KEEPD"; echo other > "$KEEPD/$R"; runused "$IMG"
ok "a different file of that name already on the computer: stopped, nothing written" '[ $RC = 1 ] && grep -q "different file" $T/out && [ "$(tr -d "\000" < $T/stick | wc -c)" -eq 0 ] && [ "$(cat "$KEEPD/$R")" = other ]'
stick; usedstick; HY300_STICK_TEST_FAT_GONE=1 runused "$IMG"
ok "it cannot be put back: says so, exit 7, the copy on the computer is good" '[ $RC = 7 ] && grep -q "could not be put back" $T/out && cmp -s "$T/orig" "$KEEPD/$R" && same'
stick; rm -rf "$FAT" "$KEEPD"; mkdir -p "$FAT"; runused "$IMG"
ok "a stick with no saved file: written as usual, nothing kept" '[ $RC = 0 ] && same && [ ! -e "$KEEPD" ] && ! grep -q "Keeping" $T/out'

echo "L. reading what a Mac says about a disk (diskutil info, as a 16 GB SanDisk stick gave it)"
cat > "$T/stickinfo" <<'INFO'
   Device Identifier:         disk4
   Device Node:               /dev/disk4
   Whole:                     Yes
   Part of Whole:             disk4
   Device / Media Name:       Cruzer Blade

   Volume Name:               Not applicable (no file system)
   Mounted:                   Not applicable (no file system)
   File System:               None

   Content (IOContent):       FDisk_partition_scheme
   OS Can Be Installed:       No
   Media Type:                Generic
   Protocol:                  USB
   SMART Status:              Not Supported

   Disk Size:                 15.4 GB (15401484288 Bytes) (exactly 30081024 512-Byte-Units)
   Device Block Size:         512 Bytes

   Media OS Use Only:         No
   Media Read-Only:           No
   Volume Read-Only:          Not applicable (no file system)

   Device Location:           External
   Removable Media:           Removable
   Media Removal:             Software-Activated

   Solid State:               Info not available
   Virtual:                   No
INFO
# macfacts [sed expressions]: the saved text, altered if asked, as the script reads it
macfacts() { if [ $# = 0 ]; then cat "$T/stickinfo"; else sed "$@" "$T/stickinfo"; fi | HY300_STICK_TEST_MACINFO=1 "$HERE/write-stick.sh"; }
ok "the stick is seen as a writable, removable USB disk" '[ "$(macfacts)" = "15401484288|yes|yes|Cruzer Blade" ]'
ok "one of its partitions is not" '[ "$(macfacts -e "s/^   Whole: .*/   Whole:                     No/" | cut -d"|" -f2)" = no ]'
ok "a read-only one is not" '[ "$(macfacts -e "s/Media Read-Only: .*/Media Read-Only:           Yes/" | cut -d"|" -f2)" = no ]'
ok "a disk image is not" '[ "$(macfacts -e "s/Virtual: .*/Virtual:                   Yes/" | cut -d"|" -f2)" = no ]'
ok "a disk inside the computer is not" '[ "$(macfacts -e "s/Device Location: .*/Device Location:           Internal/" -e "s/Removable Media: .*/Removable Media:           Fixed/" | cut -d"|" -f2,3)" = "no|no" ]'
ok "a USB hard disk is USB but not removable" '[ "$(macfacts -e "s/Removable Media: .*/Removable Media:           Fixed/" | cut -d"|" -f2,3)" = "yes|no" ]'

echo "M. reading what Linux says about a disk (lsblk -dnb -o SIZE,RM,HOTPLUG,TRAN,TYPE,RO)"
lsfacts() { echo "$1" | HY300_STICK_TEST_LSBLK=1 "$HERE/write-stick.sh"; }
ok "the same stick, as a projector running Linux gave it, is a writable, removable USB disk" '[ "$(lsfacts "15401484288 1 0 usb    disk 0")" = "15401484288|yes|yes" ]'
ok "that line marked read-only is not" '[ "$(lsfacts "15401484288 1 0 usb    disk 1" | cut -d"|" -f2)" = no ]'
ok "that line without the removable mark is USB but not removable" '[ "$(lsfacts "15401484288 0 0 usb    disk 0" | cut -d"|" -f2,3)" = "yes|no" ]'
ok "a USB backup drive (HOTPLUG says 1 for everything on USB) is not removable" '[ "$(lsfacts "250059350016 0 1 usb disk 0" | cut -d"|" -f2,3)" = "yes|no" ]'
ok "one of its partitions is not (no transport is named, so the line is a word short)" '[ "$(lsfacts "1073741824 1 0  part 0" | cut -d"|" -f2,3)" = "no|no" ]'
ok "a laptop's own disk is not" '[ "$(lsfacts "256060514304  0       0 nvme   disk  0" | cut -d"|" -f2,3)" = "no|no" ]'
ok "a loop device is not" '[ "$(lsfacts "77586432  0       0      loop  1" | cut -d"|" -f2)" = no ]'
ok "the projector's built-in storage is not" '[ "$(lsfacts "7566524416 0 0 mmc    disk 1" | cut -d"|" -f2)" = no ]'

echo "O. a computer that runs from a USB disk itself (stand-ins for lsblk, findmnt, diskutil and sudo)"
B=$T/bin; mkdir -p "$B"
printf '#!/bin/sh\necho "$FAKE_OS"\n' > "$B/uname"
printf '#!/bin/sh\nexit 1\n' > "$B/sudo"
cat > "$B/lsblk" <<'SH'
#!/bin/sh
case "$*" in
*SIZE,RM,HOTPLUG*) echo "31016853504 1 1 usb disk 0";;
*VENDOR,MODEL*) echo "SanDisk Ultra";;
*NAME,TYPE*) echo "sda disk";;
*"-nro MOUNTPOINT"*) printf "$FAKE_MOUNTS";;
*) echo "sda 28.9G";;
esac
SH
cat > "$B/diskutil" <<'SH'
#!/bin/sh
case "$*" in
"info /") printf "   Part of Whole:             disk5\n   APFS Physical Store:       $FAKE_STORE\n";;
"info disk4") cat "$FAKE_INFO";;
"list external physical") echo "/dev/disk4 (external, physical):";;
esac
SH
printf '#!/bin/sh\ncase "$*" in *by-id/usb-Stick*) echo /dev/sda;; *) exec /usr/bin/readlink "$@";; esac\n' > "$B/readlink"
chmod +x "$B"/*
# from OS [disk]: only Enter is typed at the question, so the furthest it gets is "stopped"
from() { FAKE_OS=$1 FAKE_INFO=$T/stickinfo PATH="$B:$PATH" "$HERE/write-stick.sh" "$IMG" ${2:+"$2"} > "$T/out" 2>&1 <<< ""; RC=$?; }
refused() { [ $RC = 1 ] && grep -q "refusing.*$1" "$T/out"; }
asked() { [ $RC = 1 ] && grep -q "stopped: nothing written" "$T/out"; }
export FAKE_MOUNTS FAKE_STORE=disk0s2
FAKE_MOUNTS='\n/boot/efi\n/boot\n/home\n'; from Linux sda
ok "a system on btrfs: refused" 'refused "computer is using it"'
from Linux
ok "and not offered when no disk is named" '[ $RC = 1 ] && grep -q "no USB stick found" $T/out'
from Linux /dev/disk/by-id/usb-Stick-0:0
ok "the same disk named by its /dev/disk/by-id name: seen as the same disk, and refused" 'refused "computer is using it" && grep -q "refusing sda" $T/out'
FAKE_MOUNTS='\n/boot\n/\n'; from Linux sda
ok "an encrypted system: refused" 'refused "computer is using it"'
FAKE_MOUNTS='\n/cdrom\n'; from Linux sda
ok "a live stick: refused" 'refused "mounted at /cdrom"'
FAKE_MOUNTS='\n[SWAP]\n'; from Linux sda
ok "a disk used for swap: refused" 'refused "computer is using it"'
FAKE_MOUNTS='\n\n'; from Linux sda
ok "an ordinary stick, not mounted: goes on to the question" asked
FAKE_MOUNTS='\n/media/ana/HY300STICK\n/run/media/ana/HY300LINUX\n'; from Linux sda
ok "one the desktop has opened: goes on to the question" asked
FAKE_STORE=disk4s2; from Darwin disk4
ok "a Mac started from that disk: refused" 'refused "computer runs from"'
FAKE_STORE=disk0s2; from Darwin disk4
ok "a Mac started from its own disk: goes on to the question" asked

echo "result: $pass passed, $fail failed"
[ "$fail" = 0 ]
