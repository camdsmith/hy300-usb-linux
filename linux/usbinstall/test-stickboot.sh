#!/bin/sh
# Desk test of the stick boot package's update-binary. Runs inside a
# Linux container:
#   docker run --rm --network none -v "$PWD/out/stickboot:/pkg:ro" -v "$PWD/linux/usbinstall:/src:ro" \
#     -v STOCK_RECOVERY.img:/stock.img:ro -v OLD_LINUX_RECOVERY.img:/old.img:ro debian:trixie sh /src/test-stickboot.sh
# /pkg/update-binary is the exact script signed into txupdate.zip; /pkg/stick is the stick folder.
# /stock.img: a real Android recovery image (an Android boot image with a ramdisk, never put in the repo);
# /old.img: an older Linux recovery image of this project (ramdisk size 0, another sha256).
# Stand-ins: recovery and misc are files behind by-name links, the stick is a folder under /mnt/media_rw,
# the device tree is a folder (HY300_TEST_DT), getprop is a stub, the restart is printed ("would-run").
set -u
P=/pkg; UB=$P/update-binary
IMG_SHA=$(sha256sum < $P/stick/hy300-linux/linux-recovery.img | cut -d' ' -f1)
STOCK_SHA=$(sha256sum < /stock.img | cut -d' ' -f1)
[ "$(head -c 8 /stock.img)" = "ANDROID!" ] && [ "$(head -c 8 /old.img)" = "ANDROID!" ] || { echo "stand-in images missing"; exit 1; }
B=/tmp/base; mkdir -p $B/bin
cp -r $P/stick $B/stick
cat > $B/bin/getprop <<'EOF'
#!/bin/sh
case "$1" in ro.product.device) echo "${T_DEV:-rk3326_sgo}";; ro.serialno) echo "${T_SER:-AB12cd34}";; esac
EOF
chmod 755 $B/bin/getprop
pass=0; fail=0
ok() { if eval "$2"; then echo "  ok   $1"; pass=$((pass+1)); else echo "  FAIL $1"; fail=$((fail+1)); fi; }
sha() { sha256sum < "$1" | cut -d' ' -f1; }
misc0() { dd if=$C/misc.img bs=32 count=1 2>/dev/null | sha256sum | cut -d' ' -f1; }
Z32=66687aadf862bd776c8fc18b8e9f8e20089714856ee233b3902a591d0d5f2925
S=/mnt/media_rw/STICK
SAVED=$S/hy300-linux/stock-recovery-AB12cd34.img

# setup CASE REC_SOURCE [keep]: fresh stand-ins; REC_SOURCE = stock | ours | old | junk; "keep" keeps the stick
setup() {
	C=/tmp/case-$1; rm -rf $C /tmp/dt /tmp/hy300stick /tmp/hy300-failed /tmp/hy300-reboot-recovery /tmp/hy300-stickboot.log
	[ "${3:-}" = keep ] || { rm -rf /mnt/media_rw; mkdir -p $S; cp -r $B/stick/. $S/; }
	mkdir -p $C/by-name /tmp/dt/leds/Fan_h
	printf 'Rockchip rk3326 ai voice assistant evb v11 board\000' > /tmp/dt/model
	# as the real tree: io-domains vccio1-supply -> the 1.8 V regulator (phandle 0x4a); a 3.3 V one beside it
	mkdir -p /tmp/dt/syscon@ff140000/io-domains /tmp/dt/vcc-1v8 /tmp/dt/vcc-3v3
	printf '\000\000\000\112' > /tmp/dt/syscon@ff140000/io-domains/vccio1-supply
	printf '\000\000\000\112' > /tmp/dt/vcc-1v8/phandle
	printf '\000\033\167\100' > /tmp/dt/vcc-1v8/regulator-min-microvolt
	printf '\000\033\167\100' > /tmp/dt/vcc-1v8/regulator-max-microvolt
	printf '\000\000\000\113' > /tmp/dt/vcc-3v3/phandle
	printf '\000\062\132\240' > /tmp/dt/vcc-3v3/regulator-min-microvolt
	printf '\000\062\132\240' > /tmp/dt/vcc-3v3/regulator-max-microvolt
	case "$2" in
	stock) cp /stock.img $C/rec.img;;
	ours) cp $B/stick/hy300-linux/linux-recovery.img $C/rec.img;;
	old) cp /old.img $C/rec.img;;
	junk) head -c 113246208 /dev/urandom > $C/rec.img;;
	esac
	{ printf 'boot-recovery'; head -c 19 /dev/zero; printf 'recovery\n--update_package=@/cache/recovery/block.map\n'; head -c 4000 /dev/urandom; } > $C/misc.img
	MISC_TAIL=$(dd if=$C/misc.img bs=32 skip=1 2>/dev/null | sha256sum | cut -d' ' -f1)
	ln -s $C/rec.img $C/by-name/recovery; ln -s $C/misc.img $C/by-name/misc
	REC_BEFORE=$(sha $C/rec.img); MISC0_BEFORE=$(misc0)
}
run() {  # extra env as arguments
	env PATH=$B/bin:$PATH HY300_TEST=1 HY300_TEST_BN=$C/by-name HY300_TEST_DT=/tmp/dt HY300_TEST_OTG=/nonexistent \
		HY300_TEST_USB=/nonexistent "$@" sh $UB 3 1 /data/ota_package/update.zip > $C/out.txt 2>&1
	RC=$?
}
pending() { [ ! -f $S/txupdate.zip ] && [ -f $S/txupdate-pending.zip ]; }
retired() { [ ! -f $S/txupdate.zip ] && ls $S/txupdate-stopped-*.zip >/dev/null 2>&1 && [ ! -f $S/txupdate-pending.zip ]; }
restarted() { grep -q "would-run /tmp/hy300-reboot-recovery --restart-now" $C/out.txt; }
unchanged() { [ "$(sha $C/rec.img)" = "$REC_BEFORE" ]; }

echo "A. first use on a projector: its recovery is saved to the stick, then ours is written"
setup A stock; run
ok "exit 0" '[ $RC = 0 ]'
ok "projector's recovery saved, identical to it" '[ "$(sha $SAVED)" = "$STOCK_SHA" ]'
ok "its sha256 kept next to it" 'grep -q "^$STOCK_SHA  stock-recovery-AB12cd34.img" $SAVED.sha256'
ok "recovery now = our image" '[ "$(sha $C/rec.img)" = "$IMG_SHA" ]'
ok "misc+0 cleared, rest untouched" '[ "$(misc0)" = "$Z32" ] && [ "$(dd if=$C/misc.img bs=32 skip=1 2>/dev/null | sha256sum | cut -d" " -f1)" = "$MISC_TAIL" ]'
ok "package disarmed, restart requested" 'pending && restarted'

echo "A2. the next use (Android restored its recovery): the saved copy is reused"
mv $S/txupdate-pending.zip $S/txupdate.zip; T0=$(stat -c %Y $SAVED); sleep 1
setup A2 stock keep; run
ok "exit 0, not saved again" '[ $RC = 0 ] && grep -q "already saved on the stick" $C/out.txt && [ "$(stat -c %Y $SAVED)" = "$T0" ]'
ok "recovery = our image, restart" '[ "$(sha $C/rec.img)" = "$IMG_SHA" ] && restarted'

echo "B. our Linux already in recovery"
setup B ours; run
ok "exit 0, not rewritten, restart" '[ $RC = 0 ] && unchanged && grep -q "already in recovery" $C/out.txt && restarted'
ok "nothing saved as 'Android's recovery'" '[ ! -e $SAVED ]'

echo "C. recovery is not an Android boot image"
setup C junk; run
ok "refused, untouched, misc untouched, retired" '[ $RC = 1 ] && unchanged && [ "$(misc0)" = "$MISC0_BEFORE" ] && ! restarted && retired'

echo "C2. recovery holds an older Linux image of this project"
setup C2 old; run
ok "refused with the start-Android-once advice" '[ $RC = 1 ] && grep -q "start Android once without the stick" $C/out.txt'
ok "untouched, not saved as Android's, retired" 'unchanged && [ ! -e $SAVED ] && ! restarted && retired'

echo "D. another board (device-tree model)"
setup D stock; printf 'Rockchip rk3326 863 board\000' > /tmp/dt/model; run
ok "refused, untouched, retired" '[ $RC = 1 ] && grep -q "not the HY300 TXCZ board" $C/out.txt && unchanged && retired'

echo "D2. same model text but no TXCZ fan line"
setup D2 stock; rm -rf /tmp/dt/leds/Fan_h; run
ok "refused, untouched" '[ $RC = 1 ] && grep -q "not the HY300 TXCZ board" $C/out.txt && unchanged && ! restarted'

echo "D3. its own tree runs the Wi-Fi pins at 3.3 V"
setup D3 stock; printf '\000\000\000\113' > /tmp/dt/syscon@ff140000/io-domains/vccio1-supply; run
ok "refused, untouched, retired" '[ $RC = 1 ] && grep -q "do not say its Wi-Fi pins run at 1.8 V" $C/out.txt && unchanged && ! restarted && retired'

echo "D4. its own tree says nothing about the Wi-Fi pins' voltage"
setup D4 stock; rm -rf /tmp/dt/syscon@ff140000; run
ok "refused, untouched" '[ $RC = 1 ] && grep -q "do not say its Wi-Fi pins run at 1.8 V" $C/out.txt && unchanged && ! restarted'

echo "D5. its own tree has the pin-voltage entry switched off"
setup D5 stock; printf 'disabled\000' > /tmp/dt/syscon@ff140000/io-domains/status; run
ok "refused, untouched" '[ $RC = 1 ] && grep -q "do not say its Wi-Fi pins run at 1.8 V" $C/out.txt && unchanged && ! restarted'

echo "E. other firmware (device name)"
setup E stock; run T_DEV=rk3326_go
ok "refused, untouched" '[ $RC = 1 ] && grep -q "not the rk3326_sgo firmware" $C/out.txt && unchanged && ! restarted'

echo "F. Linux image on the stick damaged"
setup F stock; rm $S/hy300-linux/linux-recovery.img; cp $B/stick/hy300-linux/linux-recovery.img $S/hy300-linux/linux-recovery.img
printf 'X' | dd of=$S/hy300-linux/linux-recovery.img bs=1 seek=5000000 conv=notrunc 2>/dev/null; run
ok "refused, untouched, retired" '[ $RC = 1 ] && grep -q "linux-recovery.img on the stick is not" $C/out.txt && unchanged && retired'

echo "H. restart helper on the stick altered"
setup H stock; rm $S/hy300-linux/reboot-recovery; printf '#!/bin/sh\nreboot recovery\n' > $S/hy300-linux/reboot-recovery; run
ok "refused, untouched" '[ $RC = 1 ] && grep -q "reboot-recovery on the stick is not" $C/out.txt && unchanged && ! restarted'

echo "I. the write fails once: the projector's own recovery (just saved) is put back"
setup I stock; run HY300_FAIL_WRITE=once
ok "stopped (exit 1), restored and checked" '[ $RC = 1 ] && grep -q "restored and checked" $C/out.txt && [ "$(sha $C/rec.img)" = "$STOCK_SHA" ]'
ok "the next start is Android, no restart, retired" '[ "$(misc0)" = "$Z32" ] && ! restarted && retired'

echo "J. the write fails every time (worst case is reported, not hidden)"
setup J stock; run HY300_FAIL_WRITE=always
ok "stopped with the start-Android advice, no restart" '[ $RC = 1 ] && grep -q "start Android normally" $C/out.txt && ! restarted'

echo "J2. the power goes in the middle of the write"
setup J2 stock; run HY300_KILL_WRITE=1
ok "recovery is half written" '! unchanged && [ "$(sha $C/rec.img)" != "$IMG_SHA" ]'
ok "but the next start is Android, with nothing on the stick to run" '[ "$(misc0)" = "$Z32" ] && pending && ! restarted'
ok "and Android's own recovery is safe on the stick" '[ "$(sha $SAVED)" = "$STOCK_SHA" ]'

echo "K. recovery partition of another size"
setup K stock; truncate -s 100000000 $C/rec.img; REC_BEFORE=$(sha $C/rec.img); run
ok "refused, untouched" '[ $RC = 1 ] && grep -q "recovery is 100000000 bytes" $C/out.txt && unchanged && ! restarted'

echo "L. no stick (30 s of looking)"
setup L stock; rm -rf $S; run
ok "refused, untouched" '[ $RC = 1 ] && grep -q "no USB stick" $C/out.txt && unchanged && ! restarted'

echo "result: $pass passed, $fail failed"
[ $fail = 0 ]
