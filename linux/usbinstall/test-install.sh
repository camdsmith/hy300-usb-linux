#!/bin/bash
# Desk test of hy300-install and hy300-android (linux/rootfs/overlay/usr/local/sbin) on small loop
# devices. No projector. Run it in a privileged Linux container, from the repo root:
#   docker run --rm --privileged -v /dev:/dev -v "$PWD/linux:/src:ro" debian:trixie bash /src/usbinstall/test-install.sh
# The scripts run as they are, except that the parts of the projector they look up (partitions, serial
# number, board, what / is) are answered by stand-ins, and "/" is a small folder. The last part cuts the power
# before every single command, and in the middle of every write to recovery, which takes a few minutes.
# Name parts to run only those, for example at the same time in several containers:
#   ... test-install.sh basic | cuts-install | cuts-install-again | cuts-android
set -u
PARTS=${*:-basic cuts-install cuts-install-again cuts-android}
command -v mkfs.ext4 >/dev/null && command -v mkfs.vfat >/dev/null || { apt-get -qq update && apt-get -qq install -y e2fsprogs dosfstools >/dev/null 2>&1; }
S=${SCRIPTS:-/src/rootfs/overlay/usr/local/sbin}
T=/t; mkdir -p $T/bin $T/dt $T/tree/etc $T/tree/bin $T/fat; pass=0; fail=0
ok() { if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1)); else echo "  FAIL $1"; fail=$((fail + 1)); fi; }
has() { case " $PARTS " in *" $1 "*) return 0;; esac; return 1; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
printf 'AB12cd34\0' > $T/dt/serial-number; printf 'hy300,txcz\0rockchip,rk3326\0' > $T/dt/compatible
head -c 3000000 /dev/urandom > $T/tree/bin/system; echo HY300INT > $T/init
echo "[init 40.00] desktop up (pids 1)" > $T/init.log
{ printf 'ANDROID!stock'; head -c 4194291 /dev/urandom; } > $T/stock.img
{ printf 'ANDROID!linux'; head -c 4194291 /dev/urandom; } > $T/linux.img
STOCK=$(sha $T/stock.img); LINUX=$(sha $T/linux.img)
dev() { truncate -s "$2" "$T/$1.img0"; losetup -f --show "$T/$1.img0"; }
MISC=$(dev misc 1M); REC=$(dev rec 4M); UD=$(dev ud 600M); FAT=$(dev fat 64M)
# only this test's own loop devices: others on this computer belong to somebody else
trap 'umount $T/fat /run/hy300-install-fat /run/hy300-install-target /run/hy300-stickfat /run/hy300-installed 2>/dev/null; losetup -d $MISC $REC $UD $FAT 2>/dev/null' EXIT
N=stock-recovery-AB12cd34.img
# the stick's first partition as it is while Linux runs from the stick: the package switched on
stick() {
	mkfs.vfat $FAT >/dev/null; mount $FAT $T/fat; mkdir $T/fat/hy300-linux
	printf '#!/system/bin/sh\nIMG_SHA=%s\nIMG_SIZE=4194304\n' $LINUX > $T/fat/txupdate.zip      # (the package holds its script unpacked)
	cp $T/linux.img $T/fat/hy300-linux/linux-recovery.img; cp $T/stock.img $T/fat/hy300-linux/$N
	(cd $T/fat/hy300-linux && sha256sum $N > $N.sha256)
	head -c 4194304 /dev/urandom > $T/fat/hy300-linux/stock-recovery-AA00other.img      # another projector's
	(cd $T/fat/hy300-linux && sha256sum stock-recovery-AA00other.img > stock-recovery-AA00other.img.sha256); umount $T/fat
	cp $T/fat.img0 $T/fat.good
}
stick

# prepare SCRIPT ROOT-DEVICE: the script with the look-ups replaced
prepare() {
	sed -e "s#/proc/device-tree#$T/dt#g" -e "s#/proc/1/root/init#$T/init#;s#/proc/1/root/run/init.log#$T/init.log#;s#/var/log/hy300/way-back.log#$T/way-back.log#" -e "s#ROOT=\$(findmnt[^)]*)#ROOT=$2#;s#^root=\$(findmnt[^)]*)#root=$2#" \
		-e 's#^UD=$(part userdata 2>/dev/null) || UD=""#UD=$(part userdata)#' -e 's#^DISK=${UD%p\*}#DISK=$MISC#' \
		-e "s#\"\${ROOT%\[0-9\]\*}1\"#$FAT#;s#\"\${root%\[0-9\]\*}1\"#$FAT#" -e "s#^need=.*#need=4000#" -e "s#cp -ax / #cp -a $T/tree/. #" \
		-e "s#\"/var/lib/hy300/\\\$N\"#\"$T/none/\$N\"#" -e 's#^sleep 5$##' \
		"$S/$1" | awk -v m="$MISC" -v r="$REC" -v u="$UD" '/^part\(\) *\{/{print "part() { case $1 in misc) echo " m ";; recovery) echo " r ";; userdata) echo " u ";; esac; }"; skip=1} !skip{print} skip&&/^}/{skip=0}' > "$T/$1"
	[ -z "${CUT:-}" ] || { n=$(grep -nF -- "$CUT" "$T/$1" | sed -n 1p | cut -d: -f1); [ -n "$n" ] || { echo "no line with $CUT"; exit 1; }; sed -i "${n}i kill -9 \$\$" "$T/$1"; }
	sh -n "$T/$1" || exit 1
}
settle() { umount /run/hy300-install-target /run/hy300-install-fat /run/hy300-stickfat /run/hy300-installed 2>/dev/null; blockdev --setrw $MISC $REC $UD $FAT; }
# the projector as it is while Linux runs from the stick. RECOVERY: stock (a minute after the desktop came up) or linux
fresh() { settle; dd if=/dev/zero of=$MISC bs=1M count=1 2>/dev/null; dd if="$T/$1.img" of=$REC bs=1M 2>/dev/null; dd if=$T/fat.good of=$FAT bs=1M 2>/dev/null; mkfs.ext4 -q -F -L android $UD; sync; rm -rf /run/hy300-*; }
run() { prepare "$1" /dev/sda2; sh "$T/$1" --yes > $T/out 2>&1; RC=$?; settle; sync; echo 3 > /proc/sys/vm/drop_caches; }
cmd() { dd if=${1:-$MISC} bs=32 count=1 2>/dev/null | tr -d '\0'; }
label() { blkid -p -o value -s LABEL $UD; }
rec() { case "$(sha ${1:-$REC})" in "$STOCK") echo stock;; "$LINUX") echo linux;; *) echo MIXED;; esac; }
on() { local r; mount -o ro ${1:-$FAT} $T/fat; [ -e $T/fat/txupdate.zip ]; r=$?; umount $T/fat; return $r; }
# what Android finds: its own data as it was, nothing at all (it makes a new filesystem then), or something it cannot use
data() { if [ "$(dd if=${1:-$UD} bs=1M count=4 2>/dev/null | tr -d '\0' | head -c 1 | wc -c)" = 0 ]; then echo empty; else blkid -p -o value -s LABEL ${1:-$UD}; fi; }
android() { [ "$(rec)" = stock ] && [ -z "$(cmd)" ] && [ "$(data)" = empty ]; }

if has basic; then
echo "A. install"
fresh stock; run hy300-install
ok "exit 0" '[ $RC = 0 ]'
ok "the system and the saved Android recovery are on it" 'mount -o ro $UD $T/fat && cmp -s $T/tree/bin/system $T/fat/bin/system && cmp -s $T/stock.img $T/fat/var/lib/hy300/$N; r=$?; umount $T/fat; [ $r = 0 ]'
ok "every start is Linux now: the kernel is in recovery and the boot message is set; the stick is on again" '[ "$(cmd)" = boot-recovery ] && [ "$(rec)" = linux ] && on'
fresh linux; run hy300-install
ok "the same with the kernel still in recovery (a start less than a minute old)" '[ $RC = 0 ] && [ "$(cmd)" = boot-recovery ] && [ "$(rec)" = linux ] && [ "$(label)" = HY300INT ]'
fresh stock; printf X | dd of=$REC bs=1 seek=9000 conv=notrunc 2>/dev/null; run hy300-install
ok "something unknown in recovery: refused, nothing changed" '[ $RC = 1 ] && [ -z "$(cmd)" ] && [ "$(label)" = android ] && grep -q "holds neither" $T/out'
fresh stock; mount $FAT $T/fat; printf X | dd of=$T/fat/hy300-linux/linux-recovery.img bs=1 seek=9000 conv=notrunc 2>/dev/null; umount $T/fat; run hy300-install
ok "the kernel on the stick is damaged: refused, nothing changed" '[ $RC = 1 ] && [ -z "$(cmd)" ] && [ "$(rec)" = stock ] && [ "$(label)" = android ] && on && grep -q "is damaged" $T/out'
fresh stock; printf boot-recovery | dd of=$MISC conv=notrunc 2>/dev/null; run hy300-install
ok "the boot message is not clear: refused before recovery is touched" '[ $RC = 1 ] && [ "$(rec)" = stock ] && [ "$(label)" = android ] && grep -q "is not clear" $T/out'
echo no > $T/no; fresh stock; prepare hy300-install /dev/sda2; sh $T/hy300-install < $T/no > $T/out 2>&1; RC=$?; settle
ok "asked, and the answer is no: nothing changed" '[ $RC = 1 ] && [ -z "$(cmd)" ] && [ "$(rec)" = stock ] && [ "$(label)" = android ] && on'
# recovery takes only half of what is written to it, and then nothing right at all
badrec() { printf '#!/bin/sh\ncase "$*" in *of=%s\ *) exec /usr/bin/dd %s;; esac\nexec /usr/bin/dd "$@"\n' $REC "$1" > $T/bin/dd; chmod 755 $T/bin/dd; }; WAS=$PATH
badrec '"$@" count=2'; fresh stock; PATH=$T/bin:$PATH; run hy300-install; PATH=$WAS
ok "the kernel does not read back right: Android's recovery is put back, nothing else is changed, the stick is on" '[ $RC = 1 ] && [ -z "$(cmd)" ] && [ "$(rec)" = stock ] && [ "$(label)" = android ] && on && grep -q "nothing was changed" $T/out'
badrec "if=/dev/urandom of=$REC bs=1M count=1 conv=notrunc"; fresh stock; PATH=$T/bin:$PATH; run hy300-install; PATH=$WAS
ok "nor does that: stopped, the boot message stays clear, Android's data is there, the stick is off" '[ $RC = 1 ] && [ -z "$(cmd)" ] && [ "$(label)" = android ] && ! on && grep -q "does not take a write" $T/out'
badrec '"$@" count=2'
fresh stock; run hy300-install; PATH=$T/bin:$PATH; run hy300-android; PATH=$WAS; rm $T/bin/dd
ok "the same on the way back: Android starts and repairs it, the stick stays off, and it says to wait ten minutes" '[ $RC = 1 ] && [ -z "$(cmd)" ] && [ "$(data)" = empty ] && ! on && grep -q "TEN MINUTES" $T/out'
echo "B. install, and the power goes"
fresh stock; CUT='mke2fs -q' run hy300-install; unset CUT
ok "before anything is erased: Android's data is still there (Linux clears the message at the next start)" '[ "$(label)" = android ] && [ "$(cmd)" = boot-recovery ] && [ "$(rec)" = linux ]'
fresh stock; CUT='cp -a ' run hy300-install; unset CUT
ok "before the copy: the next start is this Linux, which uses the stick" '[ "$(label)" = HY300INT ] && [ "$(cmd)" = boot-recovery ] && [ "$(rec)" = linux ]'
run hy300-install
ok "running it again finishes the job" '[ $RC = 0 ] && on'

echo "C. back to Android"
run hy300-android
ok "exit 0: this projector's own recovery is back, the boot message is clear, the data area is empty, the stick is on" '[ $RC = 0 ] && android && on'
run hy300-android; ok "once more: nothing to do" '[ $RC = 0 ] && android && grep -q "Pull the USB stick out" $T/out'
fresh stock; run hy300-install; prepare hy300-android $UD; sh $T/hy300-android --yes > $T/out 2>&1; RC=$?; settle
ok "started from the installed system: it asks for the stick and changes nothing" '[ $RC = 0 ] && [ "$(label)" = HY300INT ] && [ "$(rec)" = linux ] && [ "$(cmd)" = boot-recovery ] && grep -q "put the stick in" $T/out'
prepare hy300-android /dev/sda2; sh $T/hy300-android < $T/no > $T/out 2>&1; RC=$?; settle
ok "asked, and the answer is no: nothing changed" '[ $RC = 1 ] && [ "$(label)" = HY300INT ] && [ "$(rec)" = linux ] && [ "$(cmd)" = boot-recovery ] && on'
echo "D. back to Android, and somebody presses Ctrl-C or closes the window in the middle of the write"
for sig in INT HUP TERM; do
	fresh stock; run hy300-install; prepare hy300-android /dev/sda2
	# the write stops half way for a moment, and then the signal comes to everything the terminal runs
	sed -i 's#^\tdd if="$SR" of="$REC" bs=1048576 conv=fsync 2>/dev/null#sh -c "dd if=\"$SR\" of=\"$REC\" bs=1048576 count=2 2>/dev/null; echo > /t/half; sleep 1; dd if=\"$SR\" of=\"$REC\" bs=1048576 skip=2 seek=2 conv=fsync 2>/dev/null"#' $T/hy300-android
	rm -f $T/half; setsid env --default-signal=INT,HUP,TERM sh $T/hy300-android --yes > $T/out 2>&1 & p=$!     # (what a test starts with & ignores INT)
	for i in $(seq 1 100); do [ -e $T/half ] && break; sleep 0.1; done
	kill -$sig -- -$p; SENT=$?; wait $p 2>/dev/null; settle      # (setsid: the group has the number of its first process)
	ok "$sig: it finishes, and Android's recovery is whole" '[ $SENT = 0 ] && [ -e $T/half ] && android'
done
echo "E. a stick that has lost its copy of Android's recovery (written again with another program)"
fresh stock; run hy300-install; mount $FAT $T/fat; rm $T/fat/hy300-linux/$N*; umount $T/fat; run hy300-android
ok "the installed system's own copy is used" '[ $RC = 0 ] && android'
echo "F. no saved recovery of this projector (only another one's)"
fresh stock; run hy300-install; printf 'ZZ99zz99\0' > $T/dt/serial-number; run hy300-android
ok "refused, nothing changed" '[ $RC = 1 ] && [ "$(rec)" = linux ] && grep -q "no saved copy" $T/out'
printf 'AB12cd34\0' > $T/dt/serial-number
fi

# The power goes before each command in turn, and in the middle of each write to recovery. After each cut:
#   - a half-written recovery must not meet a boot message that is set, or a stick that is switched on (Android would set it);
#   - with the boot message set, there must be something in recovery that starts and knows what to do.
cat > $T/trap.sh <<'EOT'
set -T
__step() {
	[ "$BASHPID" = "$$" ] || return 0
	__n=$((__n + 1)); [ "$__n" = "$CUTAT" ] || return 0
	echo "$BASH_COMMAND" > /t/cutcmd
	case "$CUTMODE$BASH_COMMAND" in middd*'if="$'*'of="$REC"'*) eval "${BASH_COMMAND%% conv=*} count=2 conv=notrunc,fsync" 2>/dev/null;; esac
	# what has reached the storage at this moment; what is still in memory is lost
	for d in misc rec fat; do cp --sparse=always /t/$d.img0 /t/$d.cut; done
	dd if=/t/ud.img0 of=/t/ud.cut bs=1M count=4 2>/dev/null
	kill -9 $$
}
__n=0; trap '__step "$@"' DEBUG
EOT
# cuts SCRIPT PREPARATION: counts in $runs, dangerous ones in $bad, half-written recoveries in $mixed
cuts() {
	local n=1 mode r m
	runs=0; bad=0; mixed=0
	prepare "$1" /dev/sda2; sed -i 's#echo 3 > /proc/sys/vm/drop_caches#:#' "$T/$1"
	while :; do
		for mode in before mid; do
			[ $mode = mid ] && { grep -q '^dd if="$.*of="$REC"' $T/cutcmd 2>/dev/null || continue; }
			eval "$2"; rm -f $T/cutcmd
			( BASH_ENV=$T/trap.sh CUTAT=$n CUTMODE=$mode bash "$T/$1" --yes > $T/out 2>&1; : ) 2>/dev/null
			settle; [ -e $T/cutcmd ] || break 2
			runs=$((runs + 1)); r=$(rec $T/rec.cut); m=$(cmd $T/misc.cut); u=$(data $T/ud.cut)
			[ $r = MIXED ] && mixed=$((mixed + 1))
			# with the message set, only the Linux kernel may be there; with it clear, Android has to be able to use its data
			if { [ $r = MIXED ] && { [ -n "$m" ] || on $T/fat.cut; }; } || { [ -n "$m" ] && [ $r != linux ]; } || { [ -z "$m" ] && [ "$u" != android ] && [ "$u" != empty ]; }; then
				bad=$((bad + 1)); echo "       cut $mode: $(cat $T/cutcmd): recovery $r, boot message ${m:-clear}, data $u, stick on: $(on $T/fat.cut && echo yes || echo no)"
			fi
		done
		n=$((n + 1))
	done
}
if has cuts-install; then
echo "G. install: the power goes before each command, and in the middle of the write to recovery"
cuts hy300-install 'fresh stock'
ok "$runs cuts, $mixed of them with recovery half written, none of them dangerous" '[ $bad = 0 ] && [ $runs -gt 60 ] && [ $mixed -gt 0 ]'
fi
if has cuts-install-again; then
echo "H. the same with the kernel still in recovery"
cuts hy300-install 'fresh linux'
ok "$runs cuts, none of them dangerous" '[ $bad = 0 ] && [ $runs -gt 60 ]'
fi
if has cuts-android; then
echo "I. back to Android: the same"
fresh stock; run hy300-install; for d in MISC REC UD FAT; do eval "dd if=\$$d of=$T/$d.inst bs=1M conv=sparse 2>/dev/null"; done
installed() { settle; for d in MISC REC FAT; do eval "dd if=$T/$d.inst of=\$$d bs=1M 2>/dev/null"; done; dd if=$T/UD.inst of=$UD bs=1M count=4 2>/dev/null; sync; rm -rf /run/hy300-*; }
cuts hy300-android installed
ok "$runs cuts, $mixed of them with recovery half written, none of them dangerous" '[ $bad = 0 ] && [ $mixed -gt 0 ] && [ $runs -gt 50 ]'
fi

echo "result: $pass passed, $fail failed"
[ "$fail" = 0 ]
