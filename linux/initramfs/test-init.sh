#!/bin/bash
# Desk test of the startup script (linux/initramfs/init) and of hy300-give-back: both run whole, in BusyBox's shell as on
# the projector, through every way a start can go. A folder stands in for the projector: every path in a copy of the
# scripts leads into it, and commands that would reach hardware are replaced by stand-ins that keep a record. So nothing
# outside that folder is touched, and no special rights are needed. A second takes 1/50 of a second here, and eight
# starts run side by side.
#
# In a Linux that has busybox, or from the repository's folder:
#   docker run --rm --network none -v "$PWD/linux:/src:ro" hy300-build:arm64 bash /src/initramfs/test-init.sh
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
INIT=${INIT:-$HERE/init}; GIVE=${GIVE:-$HERE/hy300-give-back}           # (other files, to see whether the test notices)
BB=$(command -v busybox || ls /opt/busybox-arm64/usr/bin/busybox /opt/busybox-arm64/bin/busybox 2>/dev/null | head -n 1)
[ -n "$BB" ] && "$BB" usleep 1 || { echo "needs a busybox that runs here"; exit 1; }
# BusyBox's shell runs its own tools by starting itself again. An arm64 BusyBox that is emulated on an x86-64 computer
# cannot do that under an older QEMU (6.2 was tried), and every start here would look broken.
[ "$("$BB" sh -c 'echo abc | wc -c' 2>/dev/null)" = 4 ] ||
	{ echo "the busybox found here ($BB) is emulated and cannot run its own tools: use hy300-build:x86 on an x86-64 computer, or install busybox"; exit 1; }
TOP=$(mktemp -d); trap 'rm -rf "$TOP"' EXIT
ok() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fi; }

# The stand-ins. Shell functions, because BusyBox's shell uses its own commands before it looks for programs.
cat > "$TOP/standins" <<'EOF'
rec() { echo "$*" >> "$BOX/record"; }
sleep() { "$BB" usleep $(( $1 * 20000 )); }
usleep() { :; }
sync() { :; }
ifconfig() { :; }
uname() { echo 6.18-test; }
dmesg() { echo "kernel messages"; }
watchdog() { rec "watchdog"; }
devmem() { [ -e "$BOX/no-registers" ] && return 1; if [ $# = 3 ]; then rec "register $(printf 0x%x $(($1))) = $(printf 0x%08X $(($3)))"; printf '0x%08X\n' $(($3)) > "$BOX/reg.$(($1))"; else cat "$BOX/reg.$(($1))" 2>/dev/null || echo 0x00000000; fi; }
udhcpc() { rec "udhcpc $2"; }
readonly_now() { local d=${1##*/}; [ "$(cat "$BOX/ro/$d" 2>/dev/null)" = 1 ] || [ "$(cat "$BOX/ro/${d%p[0-9]*}" 2>/dev/null)" = 1 ]; }
blockdev() {
	local d=${2##*/}
	case "$1" in --setro) echo 1 > "$BOX/ro/$d";; --setrw) echo 0 > "$BOX/ro/$d";; --getro) cat "$BOX/ro/$d" 2>/dev/null || echo 0;;
	--getsize64) wc -c < "$2";; esac
}
dd() {
	local to a; for a in "$@"; do case "$a" in of=*) to=${a#of=};; esac; done
	case "$to" in "$BOX"/dev/mmcblk*) readonly_now "$to" && { rec "REFUSED: ${to##*/} is read-only"; return 1; }; [ -e "$BOX/broken-misc" ] && [ "${to##*/}" = mmcblk2p4 ] && return 1; rec "write ${to##*/}"
		case "$to" in
		*p4) "$BB" usleep 100000;;            # slow, so that anything that does not wait for it is caught
		*p8) { [ -z "$(head -c 32 "$BOX/dev/mmcblk2p4" | tr -d '\0')" ] && [ ! -e "$BOX/stick/txupdate.zip" ]; } || rec "UNSAFE";;
		esac;; esac
	"$BB" dd "$@"
}
findfs() {
	case "$1" in
	LABEL=HY300LINUX) [ -e "$BOX/sys/class/block/sda2" ] && echo "$BOX/dev/sda2";;
	LABEL=HY300INT) cat "$BOX/int-label" 2>/dev/null;;
	esac
}
mount() {
	local a dev dir; for a in "$@"; do dev=$dir; dir=$a; done          # the last two words
	case " $* " in
	*" -t ext4 "*) [ -e "$BOX/unreadable-${dev##*/}" ] && return 1; readonly_now "$dev" && { rec "REFUSED: ${dev##*/} is read-only"; return 1; }
		rec "root ${dev##*/} $4"; mkdir -p "$dir/etc/hy300" "$dir/proc" "$dir/sys" "$dir/dev/pts" "$dir/run" "$dir/tmp"; echo 13.8 > "$dir/etc/debian_version"
		[ -e "$BOX/no-desktop-file" ] || : > "$dir/etc/hy300/desktop";;
	*" -t vfat "*) [ "${dev##*/}" = sda1 ] && [ -e "$BOX/sys/class/block/sda1" ] || return 1; rmdir "$dir" && ln -s "$BOX/stick" "$dir";;
	esac
}
umount() { [ ! -L "$1" ] || { rm "$1"; mkdir "$1"; }; }
chroot() { local d; rec "desktop"; for d in $(cat "$BOX/desktop-goes" 2>/dev/null); do "$BB" usleep $(( ${d#*:} * 20000 )); case "$d" in up:*) : > "$BOX/up";; down:*) rm -f "$BOX/up";; esac; done; }
pidof() { [ -e "$BOX/up" ] && echo 300; }
restart() { rec "RESTART"; kill -9 -"$(cat "$BOX/group")"; }
EOF

# One projector: the internal storage with its partitions, a panel, a lamp, a fan, 50 C.
projector() {
	S=$(mktemp -d "$TOP/p.XXXX"); mkdir -p "$S"/{bin,proc/sys/vm,proc/device-tree/chosen,sys/kernel/debug,sys/class/{block,net,usb_role/x,backlight/lamp,thermal/thermal_zone0},sys/block,sys/bus/usb/devices,dev,run,mnt,ro,stick/hy300-linux}
	local card=$S/sys/devices/platform/ff390000.mmc/mmc_host/mmc2/mmc2:0001 p
	mkdir -p "$card/block/mmcblk2"; ln -s ../.. "$card/block/mmcblk2/device"; ln -s "$card/block/mmcblk2" "$S/sys/block/mmcblk2"; ln -s "$card/block/mmcblk2/mmcblk2boot0" "$S/sys/block/mmcblk2boot0"
	for p in :- boot0:- p4:misc p6:boot p8:recovery p16:userdata; do
		local d=mmcblk2${p%:*}; [ "$d" = mmcblk2 ] || mkdir -p "$card/block/mmcblk2/$d"
		echo "PARTNAME=${p#*:}" > "$card/block/mmcblk2/${d#mmcblk2}uevent.tmp"; [ "$d" = mmcblk2 ] && rm "$card/block/mmcblk2/uevent.tmp" || mv "$card/block/mmcblk2/${d#mmcblk2}uevent.tmp" "$card/block/mmcblk2/$d/uevent"
		ln -s "$card/block/mmcblk2$([ "$d" = mmcblk2 ] || echo "/$d")" "$S/sys/class/block/$d"; head -c 4096 /dev/zero > "$S/dev/$d"
	done
	{ printf 'ANDROID!stock'; head -c 262131 /dev/urandom; } > "$S/stock.img"; { printf 'ANDROID!linux'; head -c 262131 /dev/urandom; } > "$S/linux.img"
	cp "$S/linux.img" "$S/dev/mmcblk2p8"
	printf '%s\0' ${BOARD:-hy300,txcz} rockchip,rk3326 > "$S/proc/device-tree/compatible"; printf 'AB12cd34\0' > "$S/proc/device-tree/serial-number"
	echo "x /dev y" > "$S/proc/mounts"; echo "30.00 1" > "$S/proc/uptime"; echo device > "$S/sys/class/usb_role/x/role"
	echo 50000 > "$S/sys/class/thermal/thermal_zone0/temp"; echo 4 > "$S/sys/class/backlight/lamp/bl_power"; echo " gpio-11 (            |fan                 ) out hi" > "$S/sys/kernel/debug/gpio"
	printf 0x00C08080 > "$S/reg.$((0xff270000))"; printf 0x00808880 > "$S/reg.$((0xff270004))"
	ln -s /dev/null "$S/dev/null"; ln -s /dev/zero "$S/dev/zero"; : > "$S/dev/tty1"; : > "$S/dev/kmsg"; : > "$S/record"
	printf 'androidboot.storagemedia=emmc\0' > "$S/proc/device-tree/chosen/bootargs"; echo "${CMDLINE:-rdinit=/init}" > "$S/proc/cmdline"
	echo "up:20" > "$S/desktop-goes"
	printf '#!%s true\n' "$BB" > "$S/bin/busybox"
	printf '#!%s sh\necho "panel $*" >> %s/record; echo "sent: everything"\n' "$BB" "$S" > "$S/bin/txcz-panel"; chmod 755 "$S"/bin/*
	local f; for f in "$INIT:init" "$GIVE:bin/hy300-give-back"; do
		{ echo "#!$BB sh"; echo "BOX=$S; BB=$BB; . $TOP/standins"
		  sed -E -e "s#(^|[\" =(>'])/(proc|sys|dev|run|mnt|bin|sbin|tmp)/#\1$S/\2/#g" -e 's#\[ -c #[ -e #g' -e "s#> $S/dev/(tty1|kmsg)#>> $S/dev/\1#g" -e "s#echo b > $S/proc/sysrq-trigger#restart#" -e "s#(txcz-panel|u3lcd) init#$S/bin/txcz-panel init#" "${f%%:*}"; } > "$S/${f##*:}"
		chmod 755 "$S/${f##*:}"
	done
}
# The stick, as the package has left it: its own package switched off, and a copy of Android's recovery on it.
stick() {
	local usb=$S/sys/devices/platform/ff300000.usb/usb1/1-1/block/sda; mkdir -p "$usb/sda1" "$usb/sda2"; ln -s "$usb/sda1" "$S/sys/class/block/sda1"; ln -s "$usb/sda2" "$S/sys/class/block/sda2"
	: > "$S/dev/sda1"; head -c 4096 /dev/zero > "$S/dev/sda2"; printf '\x53\xef' | dd of="$S/dev/sda2" bs=1 seek=1080 conv=notrunc 2>/dev/null; printf HY300LINUX | dd of="$S/dev/sda2" bs=1 seek=1144 conv=notrunc 2>/dev/null
	cp "$S/linux.img" "$S/stick/hy300-linux/linux-recovery.img"; echo zip > "$S/stick/txupdate-pending.zip"
	cp "$S/stock.img" "$S/stick/hy300-linux/stock-recovery-AB12cd34.img"; (cd "$S/stick/hy300-linux" && sha256sum stock-recovery-AB12cd34.img > stock-recovery-AB12cd34.img.sha256)
}
pull() { rm -f "$S/sys/class/block/sda1" "$S/sys/class/block/sda2"; }
installed() {
	echo "$S/dev/mmcblk2p16" > "$S/int-label"; message boot-recovery
	printf '\x53\xef' | dd of="$S/dev/mmcblk2p16" bs=1 seek=1080 conv=notrunc 2>/dev/null; printf HY300INT | dd of="$S/dev/mmcblk2p16" bs=1 seek=1144 conv=notrunc 2>/dev/null
}
message() { { printf '%s' "$1"; head -c 32 /dev/zero; } | head -c 32 | dd of="$S/dev/mmcblk2p4" conv=notrunc 2>/dev/null; }
# Lets it run for so many seconds of its own, or until the projector restarts, and then stops it.
start() { setsid "$BB" sh "$S/init" > "$S/out" 2>&1 & local i=0; echo $! > "$S/group"; PID=$!; disown; run "$1"; }
run() { local i=0; while [ $i -lt $(($1 / 10)) ] && ! restarted; do "$BB" usleep 200000; i=$((i + 1)); done; "$BB" usleep 60000; }
stop() { kill -9 -"$PID" 2>/dev/null; "$BB" usleep 20000; }
restarted() { grep -qx RESTART "$S/record"; }
now() { dd if="$S/dev/mmcblk2p4" bs=32 count=1 2>/dev/null | tr -d '\0'; }
recovery() { if cmp -s "$S/dev/mmcblk2p8" "$S/stock.img"; then echo android; elif cmp -s "$S/dev/mmcblk2p8" "$S/linux.img"; then echo linux; else echo broken; fi; }
all_readonly() { local d; for d in "$S"/dev/mmcblk2*; do [ "$(cat "$S/ro/${d##*/}" 2>/dev/null)" = 1 ] || return 1; done; }
said() { grep -q -- "$1" "$S/dev/tty1"; }
logged() { grep -q -- "$1" "$S/run/init.log"; }
did() { grep -qx -- "$1" "$S/record"; }
before() { [ "$(grep -nx -- "$1" "$S/record" | head -n 1 | cut -d: -f1)" -lt "$(grep -nx -- "$2" "$S/record" | head -n 1 | cut -d: -f1)" ] 2>/dev/null; }
bootlog() { ls "$S/mnt/root/var/log/hy300/boots/" 2>/dev/null; }

# (With LIST=1 only one line about how each start ended, to compare two versions of the script.)
sum() {
	stop; [ -n "${LIST:-}" ] || return 1
	echo "$1 | restart: $(restarted && echo yes || echo no) | message: '$(now)' | recovery: $(recovery) | package: $(ls "$S/stick" 2>/dev/null | grep txupdate) | root: $(grep '^root' "$S/record" | tr '\n' ' ') | desktop: $(grep -c '^desktop' "$S/record") | writable: $(for d in "$S"/dev/mmcblk2*; do [ "$(cat "$S/ro/${d##*/}" 2>/dev/null)" = 1 ] || printf '%s ' "${d##*/}"; done)| writes: $(grep '^write' "$S/record" | tr '\n' ' ')| refused: $(grep -c REFUSED "$S/record") | registers: $(grep '^register' "$S/record" | cut -d' ' -f2,4 | tr '\n' ' ')| panel: $(grep -c '^panel' "$S/record") | socket: $(cat "$S/sys/class/usb_role/x/role") | lamp: $(cat "$S/sys/class/backlight/lamp/bl_power") | ten minutes: $(said "TEN MINUTES" && echo yes || echo no) | network: $(grep '^udhcpc' "$S/record") | saving: $(cat "$S/proc/sys/vm/dirty_expire_centisecs" 2>/dev/null)/$(cat "$S/proc/sys/vm/dirty_writeback_centisecs" 2>/dev/null) | logs: $(bootlog | tr '\n' ' ')"
}

s01() {
	echo "A. the stick is in"
	projector; stick; start 200
	sum A || {
	ok "the desktop starts from the stick, and saves often" 'did "root sda2 rw,noatime,commit=3" && did desktop && [ "$(cat "$S/proc/sys/vm/dirty_expire_centisecs")" = 200 ] && ! restarted'
	ok "Android has its own recovery back" '[ "$(recovery)" = android ] && [ "$(cat "$S/run/recovery")" = android ]'
	ok "the boot message is empty, and nothing else was written" '[ -z "$(now)" ] && [ "$(grep "^write" "$S/record" | sort -u)" = "write mmcblk2p8" ]'
	ok "the internal storage ends up read-only, every part" all_readonly
	ok "nothing tried to write to a part that is read-only" '! grep -q REFUSED "$S/record"'
	ok "the socket is the computer's end, and the lamp is on" '[ "$(cat "$S/sys/class/usb_role/x/role")" = host ] && [ "$(cat "$S/sys/class/backlight/lamp/bl_power")" = 0 ]'
	ok "the panel: reset line low, then high, then its settings" '[ "$(grep -E "^register|^panel" "$S/record")" = "$(printf "register 0xff270000 = 0x00808080\nregister 0xff270004 = 0x00C08880\nregister 0xff270000 = 0x00C08080\npanel init")" ]'
	ok "the log of this start is kept, with the kernel's messages" 'bootlog | grep -qx boot-0001.log && bootlog | grep -qx boot-0001.dmesg && grep -q "desktop up" "$S/mnt/root/var/log/hy300/boots/last.log"'
	}
}
s02() {
	echo "B. the package on the stick is still switched on (Android handed straight over to a Linux that was in recovery)"
	projector; stick; mv "$S/stick/txupdate-pending.zip" "$S/stick/txupdate.zip"; message boot-recovery; start 200
	sum B || {
	ok "the boot message is cleared before anything else is written" '[ -z "$(now)" ] && [ "$(grep "^write" "$S/record" | head -n 1)" = "write mmcblk2p4" ]'
	ok "the package is switched off, and Android has its recovery back" '[ -f "$S/stick/txupdate-pending.zip" ] && [ ! -e "$S/stick/txupdate.zip" ] && [ "$(recovery)" = android ] && ! restarted'
	ok "both before anything goes into recovery" 'did "write mmcblk2p8" && ! did UNSAFE'
	}
}
s03() {
	echo "C. no stick"
	projector; start 200
	sum C || {
	ok "the wall says what it is looking for, and then that it goes back" 'said "Looking for the USB stick" && said "Going back to Android"'
	ok "it says to let Android run for ten minutes, because recovery is not Android's own" 'said "TEN MINUTES"'
	ok "it restarts, with an empty boot message" 'restarted && [ -z "$(now)" ] && ! did desktop'
	}
}
s04() {
	projector; cp "$S/stock.img" "$S/dev/mmcblk2p8"; start 200
	sum C2 || ok "the same without a stick to compare with, when recovery is Android's own: it cannot know, and says so" 'restarted && said "TEN MINUTES" && [ "$(recovery)" = android ]'
}
s05() {
	echo "D. the stick goes in late"
	projector; start 40; stick; run 160
	sum D || ok "it is found, and the desktop starts" 'did "root sda2 rw,noatime,commit=3" && did desktop && [ "$(recovery)" = android ] && ! restarted'
}
s06() {
	echo "E. the Linux part of the stick cannot be read"
	projector; stick; : > "$S/unreadable-sda2"; start 200
	sum E || {
	ok "back to Android, which has its own recovery back by then" 'restarted && [ "$(recovery)" = android ] && ! did desktop && ! said "TEN MINUTES"'
	ok "the wall says what is wrong" 'said "cannot be read. Going back to Android"'
	}
}
s07() {
	echo "F. the desktop does not come up"
	projector; stick; : > "$S/desktop-goes"; start 420
	sum F || ok "back to Android after five minutes" 'restarted && [ "$(recovery)" = android ] && [ -z "$(now)" ] && logged "no desktop after 300 s"'
}
s08() {
	projector; stick; echo "up:10 down:5 up:30" > "$S/desktop-goes"; start 200
	sum F2 || ok "one that falls over and gets up again is a desktop" '! restarted && logged "desktop up"'
}
s09() {
	projector; stick; echo "up:10 down:5" > "$S/desktop-goes"; start 420
	sum F3 || ok "one that falls over and stays down is not" 'restarted && ! logged "desktop up" && [ "$(recovery)" = android ]'
}
s10() {
	echo "G. the stick is pulled out"
	projector; stick; start 100; pull; run 30
	sum G || ok "it restarts at once, and Android starts" 'restarted && [ -z "$(now)" ] && [ "$(recovery)" = android ] && said "pulled out"'
}
s11() {
	echo "H. the stick has no copy of Android's recovery"
	projector; stick; rm "$S/stick/hy300-linux/stock-recovery-AB12cd34.img"; start 200
	sum H || ok "the desktop starts, recovery stays as it is, and /run/recovery says so" 'did desktop && [ "$(recovery)" = linux ] && [ "$(cat "$S/run/recovery")" = linux ] && ! restarted'
}
s12() {
	echo "I. Linux is installed on the projector"
	projector; installed; start 200
	sum I || {
	ok "it starts from the internal storage after a short wait for a stick" 'did "root mmcblk2p16 rw,noatime,commit=3" && did desktop && ! restarted'
	ok "the boot message stays, and recovery is left alone" '[ "$(now)" = boot-recovery ] && [ "$(recovery)" = linux ] && ! grep -q "^write" "$S/record"'
	ok "only the disk and that one partition can be written to" '[ "$(for d in "$S"/dev/mmcblk2*; do [ "$(cat "$S/ro/${d##*/}")" = 1 ] || echo "${d##*/}"; done | tr "\n" " ")" = "mmcblk2 mmcblk2p16 " ]'
	}
}
s13() {
	projector; installed; message ""; start 200
	sum I2 || ok "a boot message that went missing is set again once the desktop is up" '[ "$(now)" = boot-recovery ] && [ "$(cat "$S/ro/mmcblk2")" = 0 ] && [ "$(cat "$S/ro/mmcblk2p4")" = 1 ]'
}
s14() {
	projector; installed; stick; start 200
	sum J || ok "with a stick in, it starts from the stick, and recovery is left alone" 'did "root sda2 rw,noatime,commit=3" && [ "$(recovery)" = linux ] && [ "$(now)" = boot-recovery ] && all_readonly && [ ! -e "$S/run/recovery" ]'
}
s15() {
	projector; installed; : > "$S/unreadable-mmcblk2p16"; start 200
	sum K || ok "if it does not start, it stays, says to plug the stick in, and closes the storage again" '! restarted && said "Plug the USB stick" && all_readonly && [ "$(now)" = boot-recovery ]'
}
s16() {
	projector; installed; stick; : > "$S/unreadable-sda2"; start 200
	sum L || ok "a stick that cannot be read: it stays, and says to take the stick out" '! restarted && said "Take the stick out" && [ "$(now)" = boot-recovery ]'
}
s17() {
	projector; installed; : > "$S/desktop-goes"; start 420
	sum M || ok "no desktop: it stays up, because there is no Android to go back to" '! restarted && [ "$(now)" = boot-recovery ] && logged "staying up"'
}
s18() {
	projector; echo "$S/dev/sda2" > "$S/int-label"; stick; start 200
	sum N || ok "a stick with the label of an installed Linux does not count as one" '[ "$(recovery)" = android ] && [ -z "$(now)" ]'
}
s19() {
	echo "O. heat and light"
	projector; stick; start 100; echo 80500 > "$S/sys/class/thermal/thermal_zone0/temp"; run 30
	sum O || ok "at 80 C everything stops: the waiting mode is chosen, then a restart" 'restarted && did "register 0xff010200 = 0xEF08A53C" && before "register 0xff010200 = 0xEF08A53C" RESTART'
}
s20() {
	projector; stick; echo 76000 > "$S/sys/class/thermal/thermal_zone0/temp"; start 100
	sum O2 || ok "the lamp stays off when the chip is hot" '[ "$(cat "$S/sys/class/backlight/lamp/bl_power")" = 4 ] && ! restarted'
}
s21() {
	projector; stick; echo " gpio-11 ( |fan                 ) out lo" > "$S/sys/kernel/debug/gpio"; start 100
	sum O3 || ok "and when the fan does not run" '[ "$(cat "$S/sys/class/backlight/lamp/bl_power")" = 4 ]'
}
s22() {
	echo "P. odds and ends"
	projector; mkdir "$S/later" "$S/later2"; mv "$S"/sys/block/mmcblk2* "$S/later/"; mv "$S"/sys/class/block/mmcblk2* "$S/later2/"; stick; start 10; mv "$S"/later2/* "$S/sys/class/block/"; mv "$S"/later/* "$S/sys/block/"; run 190
	sum P || ok "internal storage that shows up late is made read-only as well" 'all_readonly && [ "$(recovery)" = android ]'
}
s23() {
	projector; stick; message boot-recovery; : > "$S/broken-misc"; start 200
	sum Q || ok "a boot message that cannot be cleared: recovery is not touched, and the log says so" 'logged "NOT changed" && [ "$(recovery)" = linux ] && [ "$(cat "$S/run/recovery")" = linux ]'
}
s24() {
	projector; stick; mkdir -p "$S/sys/devices/platform/ff300000.usb/usb1/1-1/1-1.2/1-1.2:1.0/net/eth0"; ln -s "$S/sys/devices/platform/ff300000.usb/usb1/1-1/1-1.2/1-1.2:1.0/net/eth0" "$S/sys/class/net/eth0"; ln -s ../.. "$S/sys/class/net/eth0/device"; start 100
	sum R || ok "a USB network adapter gets an address" 'did "udhcpc eth0"'
}
s25() {
	BOARD=other,board projector; stick; start 100
	sum T || ok "another board's panel pins are not touched" '! grep -qE "^register|^panel" "$S/record"'
}
s26() {
	projector; stick; mkdir -p "$S/mnt/root/var/log/hy300/boots"; echo 41 > "$S/mnt/root/var/log/hy300/boots/counter"; for n in 0012 0013 0041; do : > "$S/mnt/root/var/log/hy300/boots/boot-$n.log"; done; start 100
	sum U || ok "the last 30 logs are kept" '[ "$(bootlog | grep "log$" | tr "\n" " ")" = "boot-0013.log boot-0041.log boot-0042.log last.log " ]'
}

s27() {
	projector; stick; mv "$S/stick/txupdate-pending.zip" "$S/stick/txupdate.zip"; mv "$S/stick/hy300-linux/linux-recovery.img" "$S/stick/hy300-linux/another-name.img"; message boot-recovery; start 200
	sum V || ok "a stick from another version is switched off, and its copy of Android's recovery is used" '[ ! -e "$S/stick/txupdate.zip" ] && [ "$(recovery)" = android ] && ! did UNSAFE'
}
s28() {
	projector; stick; : > "$S/no-desktop-file"; start 100
	sum W || ok "a Linux system without a desktop: it stays up" '! restarted && ! did desktop && [ "$(recovery)" = android ]'
}
s29() {
	projector; stick; : > "$S/no-registers"; start 100
	sum X || ok "registers that cannot be read do not stop the start" 'did desktop && ! restarted'
}

for f in $(declare -F | sed -n 's/^declare -f \(s[0-9][0-9]\)$/\1/p'); do
	[ -z "${ONLY:-}" ] || case " $ONLY " in *" $f "*) ;; *) continue;; esac
	( $f ) > "$TOP/$f.txt" 2>&1 &
	while [ "$(jobs -rp | wc -l)" -ge "${JOBS:-8}" ]; do sleep 0.1; done
done
wait
cat "$TOP"/s[0-9][0-9].txt
[ -z "${LIST:-}" ] || exit 0
pass=$(cat "$TOP"/s[0-9][0-9].txt | grep -c '^  ok '); fail=$(cat "$TOP"/s[0-9][0-9].txt | grep -c '^  FAIL ')
echo "result: $pass passed, $fail failed"
[ "$fail" = 0 ] && [ "$pass" -gt 0 ]
