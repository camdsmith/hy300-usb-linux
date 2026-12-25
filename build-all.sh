#!/usr/bin/env bash
# One command, from a clean checkout to a USB-stick image:
#
#   ./build-all.sh          ->  out/hy300-usb-linux.img.gz, out/SHA256SUMS, out/BUILD-INFO.txt
#
# Needs Docker (a Linux host, x86-64 or arm64, or a Mac with a Docker engine), curl and about
# 20 GB free (Docker's disk included); nothing else on the host. On an x86-64 host the arm64 root
# filesystem is built under emulation, which needs QEMU's arm64 handler (Debian/Ubuntu:
# `sudo apt install qemu-user-static`) and Docker's buildx part (with Ubuntu's own docker.io, also
# `sudo apt install docker-buildx`). The script checks for both. A first run
# from a fresh clone took a little over 20 minutes on a Mac with Apple silicon, and an hour and 40
# minutes on a four-core x86-64 PC.
#
# Every input is pinned and checked before it is used:
#   Debian base image       by digest                                       linux/Dockerfile*
#   zig 0.16.0              by sha256 (builds the static restart helper)    linux/Dockerfile*
#   Linux 6.18.65           by kernel.org's signature, from the pinned stable-kernel key   linux/build.sh
#   Seekwave driver and firmware   commit e49829a, tarball by sha256        linux/wifi/build-swt6621s.sh
#   HDMI input driver       source in this repository (from Rockchip's kernel)   linux/hdmiin/
#   update signing key      Rockchip's public SDK test key, by sha256 (below)
# The Debian packages come from deb.debian.org on the day; out/rootfs/manifest.txt lists every
# version that went in. Repeatable, but not bit-for-bit identical: timestamps, filesystem IDs and the
# package versions of the day differ between builds.
#
#   STEPS="kernel wifi rootfs package image"   (the default) runs those steps, in that order
#   AUTHKEY="ssh-ed25519 AAAA..."              optional: one ssh public key for root on the stick
#   WIFI_CONF=/path/to/wpa_supplicant.conf     optional: Wi-Fi settings to build in (ssid and psk);
#                                              scripts/wifi-settings.sh makes the file
#   HY300_OTA_KEY=... HY300_OTA_CERT=...       optional: use your own copy of the test key instead
set -euo pipefail
# files named by the caller are looked up from where the caller is
for v in WIFI_CONF HY300_OTA_KEY HY300_OTA_CERT; do
	case "${!v:-}" in ""|/*) ;; *) printf -v "$v" '%s' "$PWD/${!v}";; esac
done
cd "$(dirname "${BASH_SOURCE[0]}")"; TOP=$PWD
unset DOCKER_DEFAULT_PLATFORM        # every step that needs another platform than this computer's names it
OUT=$TOP/out; mkdir -p "$OUT/dl" "$OUT/keys"
STEPS=${STEPS:-kernel wifi rootfs package image}
BASE=debian@sha256:a99cfc517144bc59b1978475ec53b46ecabec7e43635402ee5b77cc54cd1b20a

# The firmware's update key: the test key of Rockchip's Android SDK, public for years. This copy is
# FriendlyELEC's public SDK mirror at a fixed commit; both files are checked by sha256, and the
# certificate is byte-identical to the one in the projector's /system/etc/security/otacerts.zip.
KEY_URL=https://gitlab.com/friendlyelec/rk3399-android-8.1/-/raw/da05448dcda54c51dbfa6498cd2f689e9afbca70/build/make/target/product/security
KEY_SHA=6062eea9d9d0c993906564ca644ef7b1ada2d2038bffb7343ac78b7714c955e7
CERT_SHA=10a7b524d14750a12b44472524340df6b300f1b648fb63c3b17a161bde1e08d7
CERT_SERIAL=92A528C773D7A141
SWT_COMMIT=e49829a8919391af5d564245b3292544480bbb16
SWT_SHA=9ee492ffc0db8070eaa875b8f9e2c9f511d485d169bb3d9475661eff33e056f2
SWT_TAR=$OUT/dl/swt6621s-${SWT_COMMIT:0:7}.tar.gz

say() { printf '\n==== %s\n' "$*"; }
die() { printf '\nbuild-all: %s\n' "$*" >&2; exit 1; }
sha() { { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | cut -d' ' -f1; }
fetch() {  # URL SHA256 FILE: download unless already there with the right hash
	[ -f "$3" ] && [ "$(sha "$3")" = "$2" ] && { echo "have $(basename "$3") (sha256 ok)"; return; }
	# (a download that stalls for a minute is given up and tried again)
	curl -fsSL --retry 3 --connect-timeout 30 --speed-limit 1 --speed-time 60 -o "$3.part" "$1" || die "download failed: $1"
	[ "$(sha "$3.part")" = "$2" ] || { rm -f "$3.part"; die "$(basename "$3"): wrong sha256 (wanted $2)"; }
	mv "$3.part" "$3"; echo "fetched $(basename "$3") (sha256 ok)"
}
has() { case " $STEPS " in *" $1 "*) return 0;; esac; return 1; }
[ $# = 0 ] || die "it takes no arguments. Options go in front of it, for example: WIFI_CONF=private/wifi.conf ./build-all.sh"
command -v docker >/dev/null || die "needs Docker"
command -v curl >/dev/null || die "needs curl"
docker info >/dev/null || die "cannot use Docker: it is not running, or your user may not use it (on Linux: sudo usermod -aG docker \$USER, then log in again)"
HU=$(id -u); HG=$(id -g)
case "$(uname -m)" in
arm64|aarch64) TAG=hy300-build:arm64; NATIVE_ARM=1;;
*)             TAG=hy300-build:x86;   NATIVE_ARM=0;;
esac
# building an arm64 image on another kind of computer needs Docker's newer builder; Ubuntu's docker.io comes without it
[ "$NATIVE_ARM" = 1 ] || docker buildx version >/dev/null 2>&1 || die "needs Docker's buildx part. With Ubuntu's own Docker (docker.io): sudo apt install docker-buildx. With Docker's own packages: docker-buildx-plugin"
REV=$(git -C "$TOP" rev-parse --short HEAD 2>/dev/null || echo unknown)
[ "$REV" = unknown ] || git -C "$TOP" diff --quiet HEAD 2>/dev/null || REV="$REV-dirty"
# run IMAGE CMD...: the repo at /w, as root (debootstrap and mkfs need it); hand the files back after
run() {
	local img=$1; shift
	docker run --rm -v "$TOP:/w" -w /w -e HU="$HU" -e HG="$HG" "$img" \
		bash -c 'rc=0; bash -c "$1" || rc=$?; chown -R "$HU:$HG" /w/out 2>/dev/null || true; exit $rc' _ "$*"
}

for s in $STEPS; do case "$s" in kernel|wifi|rootfs|package|image) ;; *) die "STEPS: there is no step called '$s' (kernel wifi rootfs package image)";; esac; done
if has rootfs; then                                   # say now what would only show an hour later
	[ -z "${WIFI_CONF:-}" ] || [ -f "$WIFI_CONF" ] || die "WIFI_CONF: no such file: $WIFI_CONF"
	[ -z "${WIFI_CONF:-}" ] || { grep -q '^[[:space:]]*ssid=' "$WIFI_CONF" && grep -q '^[[:space:]]*psk=' "$WIFI_CONF"; } ||
		die "WIFI_CONF needs a network block with an ssid= line and a psk= line (scripts/wifi-settings.sh makes one)"
	if [ "$NATIVE_ARM" = 0 ] && [ "$(docker run --rm --platform linux/arm64 "$BASE" uname -m)" != aarch64 ]; then
		die "this x86-64 host cannot run arm64 containers. Usually that means: install qemu-user-static, then run again (Docker's own message is above)"
	fi
fi
if has package && [ -n "${HY300_OTA_KEY:-}${HY300_OTA_CERT:-}" ]; then
	[ -f "${HY300_OTA_KEY:-}" ] && [ -f "${HY300_OTA_CERT:-}" ] || die "set both HY300_OTA_KEY and HY300_OTA_CERT, to files that exist"
fi
made_for() { [ "$(cat "$1" 2>/dev/null)" = "$(sha "$OUT/kernel/Image")" ]; }     # for the kernel now in out/?

if has kernel; then
	say "1/5 kernel and device tree (Linux 6.18.65, signature checked)"
	rm -f "$OUT/kernel/Image"        # if this step fails, the later ones must not go on with the kernel from last time
	linux/build-docker.sh || { rm -f "$OUT/kernel/Image"; die "the kernel step failed (see above)"; }
fi
(cd "$OUT/kernel" 2>/dev/null && { sha256sum -c SHA256SUMS || shasum -a 256 -c SHA256SUMS; }) >/dev/null 2>&1 ||
	die "no whole kernel in out/kernel (run the kernel step)"

if has wifi; then
	say "2/5 Seekwave SWT6621S Wi-Fi/Bluetooth modules and firmware"
	rm -f "$OUT/kernel/modules-built-for"
	fetch "https://api.github.com/repos/retro98boy/swt6621s/tarball/$SWT_COMMIT" "$SWT_SHA" "$SWT_TAR"
	linux/wifi/build-swt6621s.sh "$SWT_TAR"
	say "2/5 (second part) HDMI input driver"
	linux/hdmiin/build.sh
	# which kernel build these modules belong to: the rootfs step checks it
	sha "$OUT/kernel/Image" > "$OUT/kernel/modules-built-for"
fi

if has rootfs; then
	say "3/5 Debian 13 root filesystem with Xfce (arm64)"
	[ -d "$OUT/kernel/wifi" ] || die "no Wi-Fi modules in out/kernel/wifi (run the wifi step)"
	[ "$(cat "$OUT/kernel/modules-built-for" 2>/dev/null)" = "$(sha "$OUT/kernel/Image")" ] ||
		die "the Wi-Fi and HDMI modules in out/kernel were built for another kernel build: run the wifi step after the kernel step"
	if [ "$NATIVE_ARM" = 0 ]; then
		docker build --platform linux/arm64 -t hy300-build:arm64 -f linux/Dockerfile.arm64 linux
	else
		docker build -t hy300-build:arm64 -f linux/Dockerfile.arm64 linux
	fi
	rm -rf "$OUT/rootfs"; mkdir -p "$OUT/rootfs"
	# An image with your own key or Wi-Fi settings in it is private: say so in BUILD-INFO.txt.
	[ -z "${AUTHKEY:-}" ] || echo "an ssh key" >> "$OUT/rootfs/PRIVATE"
	[ -z "${WIFI_CONF:-}" ] || echo "Wi-Fi settings" >> "$OUT/rootfs/PRIVATE"
	WIFI_MOUNT=()
	if [ -n "${WIFI_CONF:-}" ]; then
		WIFI_MOUNT=(-v "$(cd "$(dirname "$WIFI_CONF")" && pwd)/$(basename "$WIFI_CONF"):/wificonf:ro")
	fi
	# the HDMI input driver goes in if the wifi step built it
	HDMI_MOUNT=()
	[ ! -f "$OUT/kernel/hdmiin/rk628-hdmiin.ko" ] || HDMI_MOUNT=(-v "$OUT/kernel/hdmiin:/hdmiin:ro")
	docker run --rm --privileged --platform linux/arm64 -v "$TOP/linux/rootfs:/src:ro" -v "$OUT/rootfs:/out" \
		${WIFI_MOUNT[@]+"${WIFI_MOUNT[@]}"} ${HDMI_MOUNT[@]+"${HDMI_MOUNT[@]}"} \
		-v "$OUT/kernel/wifi:/wifi:ro" -e SRC_REV="$REV" ${AUTHKEY:+-e AUTHKEY} -e HU="$HU" -e HG="$HG" \
		hy300-build:arm64 bash -c 'rc=0; bash /src/build-rootfs.sh || rc=$?; chown -R "$HU:$HG" /out 2>/dev/null || true; exit $rc'
	(cd "$OUT/rootfs" && { sha256sum -c SHA256SUMS 2>/dev/null || shasum -a 256 -c SHA256SUMS; })
	sha "$OUT/kernel/Image" > "$OUT/rootfs/built-for"
fi

if has package; then
	say "4/5 recovery image and the signed stick package"
	if [ -n "${HY300_OTA_KEY:-}" ] || [ -n "${HY300_OTA_CERT:-}" ]; then
		cp "${HY300_OTA_KEY:?set both HY300_OTA_KEY and HY300_OTA_CERT}" "$OUT/keys/testkey.pk8"
		cp "${HY300_OTA_CERT:?set both HY300_OTA_KEY and HY300_OTA_CERT}" "$OUT/keys/testkey.x509.pem"
	else
		fetch "$KEY_URL/testkey.pk8" "$KEY_SHA" "$OUT/keys/testkey.pk8"
		fetch "$KEY_URL/testkey.x509.pem" "$CERT_SHA" "$OUT/keys/testkey.x509.pem"
	fi
	run "$TAG" "set -e
		s=\$(openssl x509 -in out/keys/testkey.x509.pem -noout -serial)
		[ \"\$s\" = serial=$CERT_SERIAL ] || { echo \"certificate \$s is not the firmware's ($CERT_SERIAL)\"; exit 1; }
		linux/usbinstall/make-recovery.sh out/kernel/Image out/kernel/rk3326-hy300-txcz.dtb out/linux-recovery.img
		rm -rf out/stickboot
		HY300_OTA_KEY=out/keys/testkey.pk8 HY300_OTA_CERT=out/keys/testkey.x509.pem \
			linux/usbinstall/make-stickboot.sh out/stickboot out/linux-recovery.img"
	sha "$OUT/kernel/Image" > "$OUT/stickboot/built-for"
fi

if has image; then
	say "5/5 the stick image"
	[ -f "$OUT/rootfs/root.ext4" ] || die "no out/rootfs/root.ext4 (run the rootfs step)"
	[ -f "$OUT/stickboot/stick/txupdate.zip" ] || die "no out/stickboot (run the package step)"
	made_for "$OUT/rootfs/built-for" || die "out/rootfs was not finished, or was made for another kernel build: run the wifi and rootfs steps"
	made_for "$OUT/stickboot/built-for" || die "out/stickboot was not finished, or was made for another kernel build: run the package step"
	rm -f "$OUT/hy300-usb-linux.img" "$OUT/hy300-usb-linux.img.gz"
	# .gz and not the smaller .xz: balena's writing program (tried: 26.3.5) wrote a wrong stick from an .xz every time
	run "$TAG" "set -e
		scripts/make-stick-image.sh out/stickboot/stick out/rootfs/root.ext4 out/hy300-usb-linux.img
		sha256sum out/hy300-usb-linux.img | cut -d' ' -f1 > out/img.sha256
		gzip -n out/hy300-usb-linux.img"
	IMG_SHA=$(cat "$OUT/img.sha256"); rm -f "$OUT/img.sha256"
	(cd "$OUT" && { sha256sum hy300-usb-linux.img.gz 2>/dev/null || shasum -a 256 hy300-usb-linux.img.gz; } > SHA256SUMS)
	{
		echo "HY300 USB Linux stick image, built $(date -u '+%Y-%m-%d %H:%M UTC') from commit $REV"
		[ ! -f "$OUT/rootfs/PRIVATE" ] ||
			echo "PRIVATE IMAGE, do not share: it carries $(paste -sd, "$OUT/rootfs/PRIVATE" | sed 's/,/ and /')"
		echo "image (uncompressed)   $IMG_SHA  hy300-usb-linux.img"
		echo "image (packed)         $(sha "$OUT/hy300-usb-linux.img.gz")  hy300-usb-linux.img.gz"
		echo "kernel Image           $(sha "$OUT/kernel/Image")"
		echo "TXCZ device tree       $(sha "$OUT/kernel/rk3326-hy300-txcz.dtb")"
		echo "recovery image         $(sha "$OUT/linux-recovery.img")  linux-recovery.img"
		echo "txupdate.zip           $(sha "$OUT/stickboot/stick/txupdate.zip")"
		echo "reboot-recovery        $(sha "$OUT/stickboot/stick/hy300-linux/reboot-recovery")"
		echo "root filesystem        $(sha "$OUT/rootfs/root.ext4")  root.ext4"
		echo "signing certificate    serial $CERT_SERIAL, sha256 $(sha "$OUT/keys/testkey.x509.pem")"
		echo "startup system         $(cat "$OUT/kernel/busybox-version.txt")"
		echo "Debian packages        see out/rootfs/manifest.txt"
	} > "$OUT/BUILD-INFO.txt"
	say "done"
	cat "$OUT/BUILD-INFO.txt"
	echo
	echo "Write out/hy300-usb-linux.img.gz to a USB stick of 8 GB or more: scripts/write-stick.sh writes and"
	echo "checks it from a terminal (macOS, Linux); Raspberry Pi Imager and balenaEtcher take the .gz as it is."
fi
