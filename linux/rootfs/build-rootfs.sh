#!/usr/bin/env bash
# Build the Debian system that goes on the USB stick (arm64, Debian 13 "trixie", with the Xfce desktop)
# and pack it as an ext4 image. Runs inside the build container (privileged: debootstrap mounts /proc in
# the tree). build-all.sh does all this for you.
#   /src     linux/rootfs, read-only: packages.txt (exactly what is installed, without recommends) and
#            overlay/ (the settings and tools copied over it)
#   /wifi    optional: the Seekwave Wi-Fi modules and firmware (linux/wifi/build-swt6621s.sh)
#   /hdmiin  optional: the HDMI input driver (linux/hdmiin/build.sh)
#   /out     the result: root.ext4 (labelled HY300LINUX), SHA256SUMS, manifest.txt, apt.log
#   AUTHKEY  optional: one ssh public key for root. SRC_REV, optional, is only written into manifest.txt.
# The image has about 1 GiB free but is never larger than 3.8 GiB, so it fits an 8 GB stick with room to
# spare: if the packages need more, the free space shrinks (to 256 MiB at least), never the packages. It fails if the
# system holds ssh host keys, a VNC password, shell history or apt caches.
set -euo pipefail
LABEL=HY300LINUX; NAME=root
# without AUTHKEY nobody can log in over ssh (password logins are off)
[ -z "${AUTHKEY:-}" ] || { [ "$(printf '%s\n' "$AUTHKEY" | wc -l)" = 1 ] &&
	case "$AUTHKEY" in ssh-*|ecdsa-*|sk-*) true;; *) false;; esac; } ||
	{ echo "AUTHKEY, if given, must be exactly one ssh public key line"; exit 1; }
apt-get -qq update && apt-get -qq install -y debootstrap e2fsprogs >/dev/null
# debootstrap fetches with wget, which waits 15 minutes on a download that has stalled: a minute, then try again
printf 'timeout = 60\ntries = 5\n' >> /etc/wgetrc
R=/work/rootfs
rm -rf "$R"; mkdir -p "$R"
# Two steps: debootstrap --include of weston fails configuring dconf-service (pulled
# in by recommends). So a bare base first, then apt inside it without recommends.
trap 'cp "$R"/debootstrap/debootstrap.log /out/debootstrap.log 2>/dev/null || true' ERR
debootstrap --variant=minbase trixie "$R" http://deb.debian.org/debian
mount -t proc proc "$R/proc"; mount -o bind /dev "$R/dev"; mount -t sysfs sysfs "$R/sys"
trap 'umount "$R/proc" "$R/dev" "$R/sys" 2>/dev/null || true' EXIT
printf 'deb http://deb.debian.org/debian%s main\n' ' trixie' ' trixie-updates' '-security trixie-security' > "$R/etc/apt/sources.list"
chroot "$R" apt-get -q update --error-on=any      # or a list that cannot be fetched is skipped, the security one too
chroot "$R" env DEBIAN_FRONTEND=noninteractive apt-get -q -y upgrade > /out/apt-upgrade.log 2>&1 || { tail -30 /out/apt-upgrade.log; exit 1; }
PKGS=$(grep -v '^[[:space:]]*#' /src/packages.txt | tr -s ' \t' '\n' | sed '/^$/d')
# shellcheck disable=SC2086
chroot "$R" env DEBIAN_FRONTEND=noninteractive apt-get -q install -y --no-install-recommends $PKGS \
	> /out/apt.log 2>&1 || { tail -30 /out/apt.log; exit 1; }
# every listed package really installed (apt can succeed with a virtual name standing in)
miss=""
for p in $PKGS; do
	[ "$(chroot "$R" dpkg-query -W -f='${db:Status-Abbrev}' "$p" 2>/dev/null)" = "ii " ] || miss="$miss $p"
done
[ -z "$miss" ] || { echo "listed but not installed:$miss"; exit 1; }
umount "$R/proc" "$R/dev" "$R/sys"
# everything as root's, whoever owns the checkout, and without touching the folders that are there
tar -C /src/overlay --owner=0 --group=0 --numeric-owner --mode=u=rwX,go=rX -cf - . | tar -C "$R" --no-overwrite-dir -xpf -
# Built-in Wi-Fi and Bluetooth (Seekwave SWT6621S): the modules must come from the same kernel build
# as the kernel on the stick (vermagic).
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
# debootstrap copied the DNS settings of the computer this runs on; the projector writes its own
: > "$R/etc/resolv.conf"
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
# The ssh host keys and the machine's own ID are made on the projector at its first start
# (hy300-desktop-start): in the image they would be the same for everybody.
rm -f "$R"/etc/ssh/ssh_host_* "$R/var/lib/dbus/machine-id"
: > "$R/etc/machine-id"
ln -s /etc/machine-id "$R/var/lib/dbus/machine-id"
chroot "$R" passwd -l root >/dev/null
chroot "$R" apt-get clean
rm -rf "$R"/var/lib/apt/lists/*
mkdir -p /out
rm -f "/out/$NAME.ext4"
bad=$(cd "$R" && ls -d etc/ssh/ssh_host_* etc/hy300/vnc/passwd root/.*history home/*/.*history \
	var/cache/apt/*.bin var/cache/apt/archives/*.deb 2>/dev/null || true)
[ -z "$bad" ] || { echo "must not be in the image:" $bad; exit 1; }
bad=$(find "$R/root" "$R/etc" "$R/usr" ! -uid 0 | sed -n 1,3p)
[ -z "$bad" ] || { echo "not owned by root in the image:" $bad; exit 1; }
[ ! -s "$R/etc/machine-id" ] || { echo "a machine ID is in the image"; exit 1; }
[ ! -s "$R/etc/resolv.conf" ] || { echo "DNS settings are in the image"; exit 1; }
[ "$(cat "$R/etc/hostname")" = hy300 ] || { echo "hostname is not hy300"; exit 1; }
[ -z "${AUTHKEY:-}" ] || [ "$(grep -c . "$R/root/.ssh/authorized_keys")" = 1 ] || { echo "authorized_keys is not one key"; exit 1; }
# Size: the content plus ~1 GiB of free blocks. A first image measures the filesystem's own
# overhead (inode tables, journal); a second one is made only if the free space is off by > 64 MiB.
# Never more than MAX (3.8 GiB): together with the 1 GiB partition in front of it, that fits an 8 GB stick easily.
MAX=3891
used=$(du -sm "$R" | cut -f1)
size=$(( used + used * 6 / 100 + 64 + 1024 ))
I=/work/$NAME.ext4
free_mib() { dumpe2fs -h "$I" 2>/dev/null | awk -F: '/^Free blocks/{gsub(/ /,"",$2); print int($2*4096/1048576)}'; }
# Without two newer ext4 features, so that an older Linux (Ubuntu 22.04, say) can check and repair the stick as well.
for pass in 1 2; do
	capped=0; [ "$size" -gt "$MAX" ] && { size=$MAX; capped=1; }
	rm -f "$I"
	mke2fs -q -t ext4 -O ^orphan_file,^metadata_csum_seed -L "$LABEL" -b 4096 -d "$R" "$I" "${size}M"
	free=$(free_mib)
	[ "$capped" = 1 ] && break
	[ "$free" -ge 960 ] && [ "$free" -le 1088 ] && break
	[ "$pass" = 2 ] && { echo "free space ${free} MiB after the second image"; exit 1; }
	size=$(( size + 1024 - free ))
done
margin="~1 GiB free as planned"
if [ "$capped" = 1 ]; then
	[ "$free" -ge 256 ] || { echo "content does not fit in 3.8 GiB with 256 MiB free ($free MiB)"; exit 1; }
	margin="free margin REDUCED to $free MiB to stay within 3.8 GiB"
	echo "$margin"
fi
e2fsck -fn "$I" > /work/fsck.log 2>&1 || { cat /work/fsck.log; echo "e2fsck -fn not clean"; exit 1; }
cp "$I" "/out/$NAME.ext4"
( cd /out && sha256sum "$NAME.ext4" > SHA256SUMS )
# The manifest: what is in the image and how big it is.
dpkg_l=$(chroot "$R" env COLUMNS=200 dpkg -l)
manual=$(chroot "$R" apt-mark showmanual)
want=$(printf '%s\n' $PKGS | sort -u)
blocks=$(dumpe2fs -h "$I" 2>/dev/null | awk -F: '/^Block count/{gsub(/ /,"",$2); print $2}')
fblocks=$(dumpe2fs -h "$I" 2>/dev/null | awk -F: '/^Free blocks/{gsub(/ /,"",$2); print $2}')
rblocks=$(dumpe2fs -h "$I" 2>/dev/null | awk -F: '/^Reserved block count/{gsub(/ /,"",$2); print $2}')
{
	echo "HY300 Debian root filesystem (linux/rootfs/build-rootfs.sh)"
	echo "built:        $(date -u '+%Y-%m-%d %H:%M UTC')${SRC_REV:+ from repo commit $SRC_REV}"
	echo "overlay:      $(cd /src/overlay && find . -type f | wc -l) files from linux/rootfs/overlay"
	echo "debian:       trixie $(cat "$R/etc/debian_version"), arm64, deb.debian.org"
	echo "label:        $LABEL (ext4, 4096-byte blocks)"
	echo "image:        $NAME.ext4 $(stat -c %s "$I") bytes ($size MiB)"
	echo "size cap:     3.8 GiB = $MAX MiB: $margin"
	echo "tree:         $used MiB (du -sm)"
	echo "filesystem:   $blocks blocks; used $(( (blocks - fblocks) * 4096 / 1048576 )) MiB; free $(( fblocks * 4096 / 1048576 )) MiB (of which $(( rblocks * 4096 / 1048576 )) MiB reserved for root)"
	echo "e2fsck -fn:   clean ($(tail -n 1 /work/fsck.log))"
	echo "packages:     $(printf '%s\n' "$dpkg_l" | grep -c '^ii') installed; $(printf '%s\n' "$manual" | grep -c .) manual"
	if [ "$manual" = "$want" ]; then
		echo "manual set:   identical to packages.txt"
	else
		echo "manual set:   DIFFERS from packages.txt (< image only, > list only):"
		diff <(printf '%s\n' "$manual") <(printf '%s\n' "$want") | grep '^[<>]' | sed 's/^/              /' || true
	fi
	if [ -n "${AUTHKEY:-}" ]; then echo "ssh:          root by key only, $(chroot "$R" ssh-keygen -lf /root/.ssh/authorized_keys | awk '{print $1, $2, $NF}')"
	else echo "ssh:          no key in the image (add one to /root/.ssh/authorized_keys to log in; passwords are off)"; fi
	echo "              no host keys in the image: with a key in place they are made at the first start"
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
