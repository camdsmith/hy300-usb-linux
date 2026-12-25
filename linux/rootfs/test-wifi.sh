#!/bin/bash
# Desk test of hy300-wifi with the real wpa_supplicant and dhcpcd, on a stand-in network: a pair of virtual cables
# with a DHCP server at the other end. There is no radio, so wpa_supplicant runs its driver for wired networks, and
# "the wrong network" is one that hands out no address. In a privileged container, from the repo root:
#   docker run --rm --privileged --network none -v "$PWD/linux:/src:ro" debian:trixie bash /src/rootfs/test-wifi.sh
#   (without --network none it installs the programs it needs first)
set -u
command -v wpa_supplicant >/dev/null && command -v dhcpcd >/dev/null && command -v dnsmasq >/dev/null ||
	{ apt-get -qq update && apt-get -qq install -y wpasupplicant dhcpcd-base dnsmasq-base iproute2 procps >/dev/null 2>&1; }
W=${WIFI:-/src/rootfs/overlay/usr/local/sbin/hy300-wifi}
C=/etc/wpa_supplicant/wpa_supplicant-wlan0.conf
T=$(mktemp -d); mkdir $T/bin; pass=0; fail=0
ok() { if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1)); else echo "  FAIL $1"; fail=$((fail + 1)); fi; }
printf '#!/bin/sh\nexec /usr/sbin/wpa_supplicant -Dwired "$@"\n' > $T/bin/wpa_supplicant
printf '#!/bin/sh\n[ "$3" = scan ] && { cat %s/air 2>/dev/null; exit; }\necho "Connected to stand-in"\n' $T > $T/bin/iw; chmod 755 $T/bin/*
quick() { sed -i '/^noarp$/d' /etc/dhcpcd.conf; [ "$1" = no ] || echo noarp >> /etc/dhcpcd.conf; }     # noarp: do not ask for
quick yes                             # five seconds whether somebody has the address already
export PATH=$T/bin:$PATH
ip link set lo up; ip link add wlan0 type veth peer name ap0; ip addr add 192.168.7.1/24 dev ap0; ip link set ap0 up; ip link set wlan0 up
net() { dnsmasq --conf-file=/dev/null --port=0 --interface=ap0 --dhcp-range=192.168.7.10,192.168.7.50 --dhcp-leasefile=$T/leases --pid-file=$T/dns.pid; }
nonet() { kill "$(cat $T/dns.pid)" 2>/dev/null; sleep 0.2; }
type_in() { printf '%s\n%s\n' "$1" "$2" | sh $W > $T/out 2>&1; RC=$?; }
running() { pgrep -xc "$1"; }
trap 'pkill -x wpa_supplicant; dhcpcd -x wlan0 >/dev/null 2>&1; nonet; rm -rf $T' EXIT
net

echo "A. the first time"
type_in Home goodpassword
ok "connected, with the plain address" '[ $RC = 0 ] && grep -Eq "^Connected.* is 192\.168\.7\.[0-9]+$" $T/out'
ok "the settings are saved for next time, without the password itself" 'grep -q "ssid=\"Home\"" $C && grep -Eq "psk=[0-9a-f]{64}$" $C && ! grep -q goodpassword $C'
sh $W status > $T/st 2>&1; ok "hy300-wifi status gives the address too" 'grep -Eq "is 192\.168\.7\.[0-9]+$" $T/st'

pkill -x wpa_supplicant; dhcpcd -x wlan0 >/dev/null 2>&1; sleep 0.5; ip addr flush dev wlan0
sh $W up > $T/st 2>&1; sleep 2; sh $W status > $T/st 2>&1
ok "hy300-wifi up, as at every start, connects with the saved settings" '[ "$(running wpa_supplicant)" = 1 ] && grep -Eq "is 192\.168\.7\.[0-9]+$" $T/st'
echo "B. again, straight after it, ${ROUNDS:-15} times"
bad=0; for i in $(seq 1 ${ROUNDS:-15}); do
	type_in "Net $i" goodpassword
	[ $RC = 0 ] && [ "$(running wpa_supplicant)" = 1 ] && grep -q "ssid=\"Net $i\"" $C || { bad=$((bad + 1)); cp $T/out $T/bad.txt; }
done
[ $bad = 0 ] || sed 's/^/       | /' $T/bad.txt
ok "every one connected, with one wpa_supplicant running" '[ $bad = 0 ]'

echo "C. a network that gives no address, while the old address is still there"
nonet; quick no; sed 's/-lt 30/-lt 15/' $W > $T/quick; W0=$W; W=$T/quick
type_in Elsewhere goodpassword
ok "says Not connected: not the old address, and not one it made up itself (169.254...)" '[ $RC = 1 ] && grep -q "^Not connected" $T/out && ! grep -qE "192\.168\.7|169\.254" $T/out'
quick yes
net; W=$W0; type_in Home goodpassword
ok "and the right one works at once after it" '[ $RC = 0 ] && grep -q "^Connected" $T/out'

echo "D. what cannot be right does not replace the saved settings"
cp $C $T/before
type_in Home short; ok "a password of 5 characters: refused, settings as before" '[ $RC = 1 ] && cmp -s $C $T/before && grep -q "8 to 63" $T/out && [ ! -e $C.new ]'
type_in "" goodpassword; ok "no name: the same" '[ $RC = 1 ] && cmp -s $C $T/before'
ok "and the connection is still there" '[ "$(running wpa_supplicant)" = 1 ] && sh $W status 2>&1 | grep -q 192.168.7'

echo "E. names and passwords as they are typed"
type_in ' My "Net" #1 ' ' pass word\1 '
want=$(printf '%s\n' ' pass word\1 ' | wpa_passphrase ' My "Net" #1 ' 2>/dev/null | sed -n 's/^[[:space:]]*psk=//p')
ok "spaces at both ends, quotes, # and backslash are kept" '[ $RC = 0 ] && [ -n "$want" ] && grep -q "psk=$want" $C'

echo "F. picking from the list of networks nearby (what iw prints for them)"
bss() { printf 'BSS 02:00:00:00:00:01(on wlan0)\n\tsignal: %s dBm\n\tSSID: %s\n' "$1" "$2"; }
{ bss -80.00 Far; bss -40.00 Home; bss -70.00 Home; bss -50.00 'Caf\xc3\xa9 bar'; bss -60.00 'Bad\x1b[2Jname'; bss -65.00 3; bss -30.00 ''; } > $T/air
type_in 9 goodpassword; ok "the list: strongest first, each name once, accents right, no hidden or harmful names" \
	'[ "$(grep -E "^ +[0-9]+  " $T/out)" = "$(printf "  1  Home\n  2  Café bar\n  3  3\n  4  Far")" ]'
type_in 1 goodpassword; ok "number 1 joins the first one" '[ $RC = 0 ] && grep -q "ssid=\"Home\"" $C && grep -q "Network: Home$" $T/out'
type_in 4 goodpassword; ok "number 4 the last" '[ $RC = 0 ] && grep -q "ssid=\"Far\"" $C'
type_in 2 goodpassword; ok "a name with an accent gets the right key" '[ $RC = 0 ] && grep -q "psk=$(wpa_passphrase "Café bar" goodpassword | sed -n "s/^[[:space:]]*psk=//p")" $C'
type_in 3 goodpassword; ok "a network that is called 3 is that one" '[ $RC = 0 ] && grep -q "ssid=\"3\"" $C'
type_in Hidden goodpassword; ok "a name that is not in the list can be typed" '[ $RC = 0 ] && grep -q "ssid=\"Hidden\"" $C'
printf '1\nshort\n\n1\ngoodpassword\n\n' | sh $W menu > $T/out 2>&1; ok "from the menu: a wrong try, Enter, a right one" '[ $? = 0 ] && grep -q "^Not changed" $T/out && grep -q "^Connected\." $T/out'

echo "result: $pass passed, $fail failed"
[ "$fail" = 0 ]
