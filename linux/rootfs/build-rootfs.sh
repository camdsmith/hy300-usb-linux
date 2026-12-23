#!/usr/bin/env bash
# Build the HY300 Debian root filesystem (arm64, trixie) and pack it as an ext4 image, gzipped.
# Runs inside the build container (privileged: debootstrap mounts /proc in the tree).
#   /src = linux/rootfs (read-only), /out = output dir. AUTHKEY = one ssh public key line (optional for the stick).
#
# Two variants, the same steps (VARIANT=card is the default):
#   VARIANT=card   the SD card's userdata partition, written to the card:
#                  label hy300root, /out/hy300root.ext4 + .ext4.gz (gzip -1) + SHA256SUMS; the
#                  package list below; the Seekwave Wi-Fi modules if mounted at /wifi; content +
#                  40% + 256 MiB.
#   VARIANT=stick  Linux's root on a USB stick (the TXCZ board; build-rootfs-stick.sh sets this): label
#                  HY300LINUX, /out/root.ext4 + root.ext4.gz (gzip -n) + SHA256SUMS + manifest.txt
#                  (dpkg -l, sizes). root.ext4 goes into the stick image's second partition
#                  (scripts/make-stick-image.sh). Exactly the packages
#                  in packages-unit2-manual.txt (`apt-mark showmanual` on the working Q2707
#                  desktop), without recommends; the Seekwave Wi-Fi modules and firmware if
#                  mounted at /wifi; content + ~1 GiB free, but at most 3.8 GiB in all (so the
#                  image fits an 8 GB stick with room to spare): if the content needs more, the free margin shrinks (256 MiB at
#                  least), never the packages. AUTHKEY optional. It fails if the tree holds ssh host
#                  keys, a VNC password, shell history or apt caches.
# Example (from the repo root; build-all.sh does this for you):
#   docker run --rm --privileged -v "$PWD/linux/rootfs:/src:ro" \
#     -v OUTDIR:/out -e AUTHKEY="$(cat KEY.pub)" -e SRC_REV="$(git rev-parse --short HEAD)" \
#     hy300-build:arm64 bash /src/build-rootfs-stick.sh
set -euo pipefail
VARIANT=${VARIANT:-card}
case "$VARIANT" in
card)  LABEL=hy300root;  NAME=hy300root;;
stick) LABEL=HY300LINUX; NAME=root
       # AUTHKEY optional: without it nobody can log in over ssh (password logins are off)
       [ -z "${AUTHKEY:-}" ] || { [ "$(printf '%s\n' "$AUTHKEY" | wc -l)" = 1 ] &&
       case "$AUTHKEY" in ssh-*|ecdsa-*|sk-*) true;; *) false;; esac; } ||
       { echo "stick: AUTHKEY, if given, must be exactly one ssh public key line"; exit 1; };;
*)     echo "VARIANT must be card or stick"; exit 1;;
esac
apt-get -qq update && apt-get -qq install -y debootstrap e2fsprogs >/dev/null
R=/work/rootfs
rm -rf "$R"; mkdir -p "$R"
# Two steps: debootstrap --include of weston fails configuring dconf-service (pulled
# in by recommends). So a bare base first, then apt inside it without recommends.
trap 'cp "$R"/debootstrap/debootstrap.log /out/debootstrap.log 2>/dev/null || true' ERR
debootstrap --variant=minbase trixie "$R" http://deb.debian.org/debian
mount -t proc proc "$R/proc"; mount -o bind /dev "$R/dev"; mount -t sysfs sysfs "$R/sys"
trap 'umount "$R/proc" "$R/dev" "$R/sys" 2>/dev/null || true' EXIT
chroot "$R" apt-get -q update
if [ "$VARIANT" = stick ]; then
	PKGS=$(grep -v '^[[:space:]]*#' /src/packages-unit2-manual.txt | tr -s ' \t' '\n' | sed '/^$/d')
else
	PKGS="weston seatd udev openssh-server iproute2 procps kmod e2fsprogs less nano
	fonts-dejavu-core libinput-tools evtest mesa-utils-bin
	thunar mousepad ristretto mpv firefox-esr adwaita-icon-theme hicolor-icon-theme
	avahi-daemon ntpsec-ntpdate iw wpasupplicant dhcpcd-base curl ir-keytable bluez
	xserver-xorg-core xserver-xorg-input-libinput xinit xauth x11-xserver-utils dbus-x11
	xfce4-session xfwm4 xfce4-panel xfdesktop4 xfce4-settings xfconf xfce4-terminal xfce4-appfinder
	xfce4-notifyd xfce4-whiskermenu-plugin yaru-theme-gtk yaru-theme-icon gtk2-engines-pixbuf
	x11vnc fonts-noto-core librsvg2-common
	alsa-utils pipewire pipewire-pulse pipewire-alsa wireplumber pulseaudio-utils xfce4-pulseaudio-plugin
	v4l-utils"
fi
# shellcheck disable=SC2086
chroot "$R" env DEBIAN_FRONTEND=noninteractive apt-get -q install -y --no-install-recommends $PKGS \
	> /out/apt.log 2>&1 || { tail -30 /out/apt.log; exit 1; }
if [ "$VARIANT" = stick ]; then
	# every listed package really installed (apt can succeed with a virtual name standing in)
	miss=""
	for p in $PKGS; do
		[ "$(chroot "$R" dpkg-query -W -f='${db:Status-Abbrev}' "$p" 2>/dev/null)" = "ii " ] || miss="$miss $p"
	done
	[ -z "$miss" ] || { echo "stick: listed but not installed:$miss"; exit 1; }
fi
umount "$R/proc" "$R/dev" "$R/sys"
cp -a /src/overlay/. "$R/"
# Built-in Wi-Fi/BT (Seekwave SWT6621S): if the modules from linux/wifi/build-swt6621s.sh are
# mounted at /wifi (the .ko files and a firmware/ directory), put them in the tree. They must come
# from the same kernel build as the kernel that boots the tree (vermagic). The TXCZ board (USB stick)
# has the same Seekwave chip (SDIO 1ffe:6621).
if [ -d /wifi ] && ls /wifi/*.ko >/dev/null 2>&1; then
	KV=$(strings /wifi/swt6621s_wifi.ko | sed -n 's/^vermagic=\([^ ]*\).*/\1/p' | head -n 1)
	mkdir -p "$R/lib/modules/$KV/extra" "$R/lib/firmware"
	cp /wifi/*.ko "$R/lib/modules/$KV/extra/"
	cp /wifi/firmware/SWT6621S_* /wifi/firmware/sv6160lite.nvbin "$R/lib/firmware/"
	chroot "$R" depmod -a "$KV" 2>/dev/null || true
	echo "Wi-Fi modules for $KV and firmware added"
fi
# HDMI input driver (linux/hdmiin/build.sh), if it is mounted at /hdmiin. The same rule: it must
# come from the same kernel build. hy300-hdmi loads it when it is wanted; the overlay's
# /etc/modprobe.d/hy300-hdmiin.conf keeps it from loading by itself.
if [ -f /hdmiin/rk628-hdmiin.ko ]; then
	KV=$(strings /hdmiin/rk628-hdmiin.ko | sed -n 's/^vermagic=\([^ ]*\).*/\1/p' | head -n 1)
	mkdir -p "$R/lib/modules/$KV/extra"
	cp /hdmiin/rk628-hdmiin.ko "$R/lib/modules/$KV/extra/"
	chroot "$R" depmod -a "$KV" 2>/dev/null || true
	echo "HDMI input driver for $KV added"
fi
echo hy300 > "$R/etc/hostname"
printf '127.0.0.1 localhost\n127.0.1.1 hy300\n' > "$R/etc/hosts"
mkdir -p "$R/root/.ssh" && chmod 700 "$R/root/.ssh"
[ -n "${AUTHKEY:-}" ] && echo "$AUTHKEY" > "$R/root/.ssh/authorized_keys" && chmod 600 "$R/root/.ssh/authorized_keys"
# Wi-Fi settings, if a wpa_supplicant file is mounted at /wificonf (build-all.sh WIFI_CONF=FILE):
# the projector then joins that network by itself. The image is private from then on.
WIFI_IN=0
if [ -f /wificonf ]; then
	grep -q '^[[:space:]]*ssid=' /wificonf && grep -q '^[[:space:]]*psk=' /wificonf ||
		{ echo "WIFI_CONF needs a network block with an ssid= line and a psk= line"; exit 1; }
	mkdir -p "$R/etc/wpa_supplicant"
	install -m 600 /wificonf "$R/etc/wpa_supplicant/wpa_supplicant-wlan0.conf"
	WIFI_IN=1
fi
rm -f "$R"/etc/ssh/ssh_host_*            # made on the projector at first start
chroot "$R" passwd -l root >/dev/null
chroot "$R" apt-get clean
rm -rf "$R"/var/lib/apt/lists/*
mkdir -p /out
rm -f "/out/$NAME.ext4" "/out/$NAME.ext4.gz"
if [ "$VARIANT" = card ]; then
	used=$(du -sm "$R" | cut -f1)
	size=$(( (used * 14 / 10 + 256) ))       # MiB: content + 40% + 256 MiB; grown on the projector later
	mke2fs -q -t ext4 -L "$LABEL" -b 4096 -d "$R" "/out/$NAME.ext4" "${size}M"
	gzip -1 -c "/out/$NAME.ext4" > "/out/$NAME.ext4.gz"
	sha256sum "/out/$NAME.ext4" "/out/$NAME.ext4.gz" > /out/SHA256SUMS
	echo "tree ${used} MiB; image ${size} MiB; $(stat -c %s "/out/$NAME.ext4.gz") bytes gzipped"
	exit 0
fi

# ---- stick variant from here
bad=$(cd "$R" && ls -d etc/ssh/ssh_host_* etc/hy300/vnc/passwd root/.*history home/*/.*history \
	var/cache/apt/*.bin var/cache/apt/archives/*.deb 2>/dev/null || true)
[ -z "$bad" ] || { echo "stick: must not be in the image:" $bad; exit 1; }
[ "$(cat "$R/etc/hostname")" = hy300 ] || { echo "stick: hostname is not hy300"; exit 1; }
[ -z "${AUTHKEY:-}" ] || [ "$(grep -c . "$R/root/.ssh/authorized_keys")" = 1 ] || { echo "stick: authorized_keys is not one key"; exit 1; }
# Size: the content plus ~1 GiB of free blocks. A first image measures the filesystem's own
# overhead (inode tables, journal); a second one is made only if the free space is off by > 64 MiB.
# Never more than MAX (3.8 GiB): the simple stick is FAT32, whose files must be under 4 GiB.
MAX=3891
used=$(du -sm "$R" | cut -f1)
size=$(( used + used * 6 / 100 + 64 + 1024 ))
I=/work/$NAME.ext4
free_mib() { dumpe2fs -h "$I" 2>/dev/null | awk -F: '/^Free blocks/{gsub(/ /,"",$2); print int($2*4096/1048576)}'; }
for pass in 1 2; do
	capped=0; [ "$size" -gt "$MAX" ] && { size=$MAX; capped=1; }
	rm -f "$I"
	mke2fs -q -t ext4 -L "$LABEL" -b 4096 -d "$R" "$I" "${size}M"
	free=$(free_mib)
	[ "$capped" = 1 ] && break
	[ "$free" -ge 960 ] && [ "$free" -le 1088 ] && break
	[ "$pass" = 2 ] && { echo "stick: free space ${free} MiB after the second image"; exit 1; }
	size=$(( size + 1024 - free ))
done
margin="~1 GiB free as planned"
if [ "$capped" = 1 ]; then
	[ "$free" -ge 256 ] || { echo "stick: content does not fit in 3.8 GiB with 256 MiB free ($free MiB)"; exit 1; }
	margin="free margin REDUCED to $free MiB to stay within 3.8 GiB"
	echo "stick: $margin"
fi
[ "$(stat -c %s "$I")" -lt 4294967296 ] || { echo "stick: image is not under 4 GiB (FAT32)"; exit 1; }
e2fsck -fn "$I" > /work/fsck.log 2>&1 || { cat /work/fsck.log; echo "stick: e2fsck -fn not clean"; exit 1; }
cp "$I" "/out/$NAME.ext4"
gzip -n -c "$I" > "/out/$NAME.ext4.gz"
( cd /out && sha256sum "$NAME.ext4" "$NAME.ext4.gz" > SHA256SUMS )
# The manifest: what is in the image and how big it is.
dpkg_l=$(chroot "$R" env COLUMNS=200 dpkg -l)
manual=$(chroot "$R" apt-mark showmanual)
want=$(printf '%s\n' $PKGS | sort -u)
blocks=$(dumpe2fs -h "$I" 2>/dev/null | awk -F: '/^Block count/{gsub(/ /,"",$2); print $2}')
fblocks=$(dumpe2fs -h "$I" 2>/dev/null | awk -F: '/^Free blocks/{gsub(/ /,"",$2); print $2}')
rblocks=$(dumpe2fs -h "$I" 2>/dev/null | awk -F: '/^Reserved block count/{gsub(/ /,"",$2); print $2}')
{
	echo "HY300 Debian root filesystem, stick variant (linux/rootfs/build-rootfs-stick.sh)"
	echo "built:        $(date -u '+%Y-%m-%d %H:%M UTC')${SRC_REV:+ from repo commit $SRC_REV}"
	echo "overlay:      $(cd /src/overlay && find . -type f | wc -l) files from linux/rootfs/overlay"
	echo "debian:       trixie $(cat "$R/etc/debian_version"), arm64, deb.debian.org"
	echo "label:        $LABEL (ext4, 4096-byte blocks)"
	echo "image:        $NAME.ext4 $(stat -c %s "$I") bytes ($size MiB); gzipped $(stat -c %s "/out/$NAME.ext4.gz") bytes"
	echo "size cap:     3.8 GiB = $MAX MiB: $margin"
	echo "tree:         $used MiB (du -sm)"
	echo "filesystem:   $blocks blocks; used $(( (blocks - fblocks) * 4096 / 1048576 )) MiB; free $(( fblocks * 4096 / 1048576 )) MiB (of which $(( rblocks * 4096 / 1048576 )) MiB reserved for root)"
	echo "e2fsck -fn:   clean ($(tail -n 1 /work/fsck.log))"
	echo "packages:     $(printf '%s\n' "$dpkg_l" | grep -c '^ii') installed; $(printf '%s\n' "$manual" | grep -c .) manual"
	if [ "$manual" = "$want" ]; then
		echo "manual set:   identical to packages-unit2-manual.txt (unit 2's apt-mark showmanual)"
	else
		echo "manual set:   DIFFERS from packages-unit2-manual.txt (< image only, > unit 2 only):"
		diff <(printf '%s\n' "$manual") <(printf '%s\n' "$want") | grep '^[<>]' | sed 's/^/              /' || true
	fi
	if [ -n "${AUTHKEY:-}" ]; then echo "ssh:          root by key only, $(chroot "$R" ssh-keygen -lf /root/.ssh/authorized_keys | awk '{print $1, $2, $NF}')"
	else echo "ssh:          no key in the image (add one to /root/.ssh/authorized_keys to log in; passwords are off)"; fi
	echo "              no host keys in the image: hy300-desktop-start runs ssh-keygen -A at first start"
	if [ "$WIFI_IN" = 1 ]; then
		echo "wifi:         settings for one network built in (a private image: do not share it)"
		echo "not included: VNC password, ssh host keys, shell history, apt lists and caches"
	else
		echo "not included: VNC password, Wi-Fi settings, ssh host keys, shell history, apt lists and caches"
	fi
	echo
	echo "---- sha256"
	cat /out/SHA256SUMS
	echo
	echo "---- dpkg -l"
	printf '%s\n' "$dpkg_l"
} > /out/manifest.txt
sed -n '1,/^---- sha256/p' /out/manifest.txt
