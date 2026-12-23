#!/usr/bin/env bash
# Make the Wi-Fi settings file for a private stick image.
#
#   scripts/wifi-settings.sh FILE         asks for the network's name and its password
#   WIFI_CONF=FILE ./build-all.sh         then builds an image that joins that network by itself
#
# The password is typed without being shown and is not kept. The file holds a key worked out
# from it (the same key wpa_passphrase makes), which opens that one network. Keep the file, and
# any image built with it, to yourself. private/ in this repository is ignored by git, so
# private/wifi.conf is a safe place; anywhere else inside the repository is refused.
set -uo pipefail
die() { echo "wifi-settings: $*" >&2; exit 1; }
[ $# = 1 ] && [ "${1#-}" = "$1" ] || { sed -n '2,5p' "${BASH_SOURCE[0]}" | cut -c3-; exit 2; }
OUT=$1
command -v python3 >/dev/null || die "needs python3"
DIR=$(dirname "$OUT"); mkdir -p "$DIR" || die "cannot make $DIR"
if git -C "$DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
   ! git -C "$DIR" check-ignore -q "$(basename "$OUT")"; then
	die "$OUT is inside a git repository and git would pick it up. Use private/wifi.conf, or a place outside the repository."
fi

printf 'Network name: '; IFS= read -r ssid || die "no network name given"
while :; do
	printf 'Password (not shown): '; IFS= read -rs p1 || die "no password given"; echo
	printf 'Password again:       '; IFS= read -rs p2 || die "no password given"; echo
	[ "$p1" = "$p2" ] && break
	echo "The two did not match. Try again."
done
umask 077
# the name and the password go to python on its standard input, never on a command line
if printf '%s\n%s\n' "$ssid" "$p1" | python3 -c '
import hashlib, sys
ssid = sys.stdin.readline().rstrip("\n")
password = sys.stdin.readline().rstrip("\n")
if not ssid or len(ssid.encode()) > 32:
    sys.exit("the network name must be 1 to 32 bytes long")
if not 8 <= len(password) <= 63:
    sys.exit("the password must be 8 to 63 characters long")
key = hashlib.pbkdf2_hmac("sha1", password.encode(), ssid.encode(), 4096, 32).hex()
print("ctrl_interface=/run/wpa_supplicant")
print("update_config=1")
print("network={")
print("\tssid=%s" % ssid.encode().hex())
print("\tpsk=%s" % key)
print("}")
' > "$OUT.new"; then
	mv "$OUT.new" "$OUT"
	echo "Saved: $OUT (for the network \"$ssid\"). Build with: WIFI_CONF=$OUT ./build-all.sh"
else
	rm -f "$OUT.new"
	die "nothing saved"
fi
unset p1 p2
