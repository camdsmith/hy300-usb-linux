#!/usr/bin/env bash
# One command, from a clean checkout to a USB-stick image you can write with balenaEtcher:
#
#   ./build-all.sh          ->  out/hy300-usb-linux.img.xz, out/SHA256SUMS, out/BUILD-INFO.txt
#
# Needs Docker (a Linux host, x86-64 or arm64, or a Mac with a Docker engine), curl and about
# 20 GB free (Docker's disk included); nothing else on the host. On an x86-64 host the arm64 root
# filesystem is built under emulation, which needs QEMU's arm64 handler registered first
# (Debian/Ubuntu: `sudo apt install qemu-user-static`). The script checks for it. A first run
# from a fresh clone took a little over 20 minutes on a Mac with Apple silicon; it has not been
# run on an x86-64 host yet, where it will take longer.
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
cd "$(dirname "${BASH_SOURCE[0]}")"; TOP=$PWD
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
	curl -fsSL --retry 3 -o "$3.part" "$1" || die "download failed: $1"
	[ "$(sha "$3.part")" = "$2" ] || { rm -f "$3.part"; die "$(basename "$3"): wrong sha256 (wanted $2)"; }
	mv "$3.part" "$3"; echo "fetched $(basename "$3") (sha256 ok)"
}
has() { case " $STEPS " in *" $1 "*) return 0;; esac; return 1; }
command -v docker >/dev/null || die "needs Docker"
command -v curl >/dev/null || die "needs curl"
docker info >/dev/null 2>&1 || die "Docker is installed but not running"
HU=$(id -u); HG=$(id -g)
case "$(uname -m)" in
arm64|aarch64) TAG=hy300-build:arm64; NATIVE_ARM=1;;
*)             TAG=hy300-build:x86;   NATIVE_ARM=0;;
esac
REV=$(git -C "$TOP" rev-parse --short HEAD 2>/dev/null || echo unknown)
[ "$REV" = unknown ] || git -C "$TOP" diff --quiet HEAD 2>/dev/null || REV="$REV-dirty"
# run IMAGE CMD...: the repo at /w, as root (debootstrap and mkfs need it); hand the files back after
run() {
	local img=$1; shift
	docker run --rm -v "$TOP:/w" -w /w -e HU="$HU" -e HG="$HG" "$img" \
		bash -c 'rc=0; bash -c "$1" || rc=$?; chown -R "$HU:$HG" /w/out 2>/dev/null || true; exit $rc' _ "$*"
}

if has kernel; then
	say "1/5 kernel and device trees (Linux 6.18.65, signature checked)"
	VARIANT=desk3 linux/build-docker.sh
fi
[ -f "$OUT/linux-desk3/Image" ] || die "no kernel in out/linux-desk3 (run the kernel step)"

if has wifi; then
	say "2/5 Seekwave SWT6621S Wi-Fi/Bluetooth modules and firmware"
	fetch "https://api.github.com/repos/retro98boy/swt6621s/tarball/$SWT_COMMIT" "$SWT_SHA" "$SWT_TAR"
	VARIANT=desk3 linux/wifi/build-swt6621s.sh "$SWT_TAR"
	say "2/5 (second part) HDMI input driver"
	VARIANT=desk3 linux/hdmiin/build.sh
	# which kernel build these modules belong to: the rootfs step checks it
	sha "$OUT/linux-desk3/Image" > "$OUT/linux-desk3/modules-built-for"
fi

if has rootfs; then
	say "3/5 Debian 13 root filesystem with Xfce (arm64)"
	[ -d "$OUT/linux-desk3/wifi" ] || die "no Wi-Fi modules in out/linux-desk3/wifi (run the wifi step)"
	[ "$(cat "$OUT/linux-desk3/modules-built-for" 2>/dev/null)" = "$(sha "$OUT/linux-desk3/Image")" ] ||
		die "the Wi-Fi and HDMI modules in out/linux-desk3 were built for another kernel build: run the wifi step after the kernel step"
	if [ "$NATIVE_ARM" = 0 ]; then
		[ "$(docker run --rm --platform linux/arm64 "$BASE" uname -m 2>/dev/null)" = aarch64 ] ||
			die "this x86-64 host cannot run arm64 containers: install qemu-user-static (binfmt), then run again"
		docker build --platform linux/arm64 -t hy300-build:arm64 -f linux/Dockerfile.arm64 linux
	else
		docker build -t hy300-build:arm64 -f linux/Dockerfile.arm64 linux
	fi
	rm -rf "$OUT/rootfs"; mkdir -p "$OUT/rootfs"
	WIFI_MOUNT=()
	if [ -n "${WIFI_CONF:-}" ]; then
		[ -f "$WIFI_CONF" ] || die "WIFI_CONF: no such file: $WIFI_CONF"
		WIFI_MOUNT=(-v "$(cd "$(dirname "$WIFI_CONF")" && pwd)/$(basename "$WIFI_CONF"):/wificonf:ro")
	fi
	# the HDMI input driver goes in if the wifi step built it
	HDMI_MOUNT=()
	[ ! -f "$OUT/linux-desk3/hdmiin/rk628-hdmiin.ko" ] || HDMI_MOUNT=(-v "$OUT/linux-desk3/hdmiin:/hdmiin:ro")
	docker run --rm --privileged --platform linux/arm64 -v "$TOP/linux/rootfs:/src:ro" -v "$OUT/rootfs:/out" \
		${WIFI_MOUNT[@]+"${WIFI_MOUNT[@]}"} ${HDMI_MOUNT[@]+"${HDMI_MOUNT[@]}"} \
		-v "$OUT/linux-desk3/wifi:/wifi:ro" -e SRC_REV="$REV" ${AUTHKEY:+-e AUTHKEY} -e HU="$HU" -e HG="$HG" \
		hy300-build:arm64 bash -c 'rc=0; bash /src/build-rootfs-stick.sh || rc=$?; chown -R "$HU:$HG" /out 2>/dev/null || true; exit $rc'
	(cd "$OUT/rootfs" && { sha256sum -c SHA256SUMS 2>/dev/null || shasum -a 256 -c SHA256SUMS; })
	rm -f "$OUT/rootfs/root.ext4.gz"      # not used by the stick image; saves a gigabyte
	# An image with your own key or Wi-Fi settings in it is private: say so in BUILD-INFO.txt.
	rm -f "$OUT/rootfs/PRIVATE"
	[ -z "${AUTHKEY:-}" ] || echo "an ssh key" >> "$OUT/rootfs/PRIVATE"
	[ -z "${WIFI_CONF:-}" ] || echo "Wi-Fi settings" >> "$OUT/rootfs/PRIVATE"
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
		linux/usbinstall/make-u3-recovery.sh out/linux-desk3/Image out/linux-desk3/rk3326-hy300-unit3.dtb default out/u3rec.img
		rm -rf out/stickboot
		HY300_OTA_KEY=out/keys/testkey.pk8 HY300_OTA_CERT=out/keys/testkey.x509.pem \
			linux/usbinstall/make-stickboot.sh out/stickboot out/u3rec.img"
fi

if has image; then
	say "5/5 the stick image"
	[ -f "$OUT/rootfs/root.ext4" ] || die "no out/rootfs/root.ext4 (run the rootfs step)"
	[ -f "$OUT/stickboot/stick/txupdate.zip" ] || die "no out/stickboot (run the package step)"
	rm -f "$OUT/hy300-usb-linux.img" "$OUT/hy300-usb-linux.img.xz"
	run "$TAG" "set -e
		scripts/make-stick-image.sh out/stickboot/stick out/rootfs/root.ext4 out/hy300-usb-linux.img
		sha256sum out/hy300-usb-linux.img | cut -d' ' -f1 > out/img.sha256
		xz -T0 -6 out/hy300-usb-linux.img"
	IMG_SHA=$(cat "$OUT/img.sha256"); rm -f "$OUT/img.sha256"
	(cd "$OUT" && { sha256sum hy300-usb-linux.img.xz 2>/dev/null || shasum -a 256 hy300-usb-linux.img.xz; } > SHA256SUMS)
	{
		echo "HY300 USB Linux stick image, built $(date -u '+%Y-%m-%d %H:%M UTC') from commit $REV"
		[ ! -f "$OUT/rootfs/PRIVATE" ] ||
			echo "PRIVATE IMAGE, do not share: it carries $(paste -sd, "$OUT/rootfs/PRIVATE" | sed 's/,/ and /')"
		echo "image (uncompressed)   $IMG_SHA  hy300-usb-linux.img"
		echo "image (xz)             $(sha "$OUT/hy300-usb-linux.img.xz")  hy300-usb-linux.img.xz"
		echo "kernel Image           $(sha "$OUT/linux-desk3/Image")"
		echo "TXCZ device tree       $(sha "$OUT/linux-desk3/rk3326-hy300-unit3.dtb")"
		echo "recovery image         $(sha "$OUT/u3rec.img")  u3rec.img"
		echo "txupdate.zip           $(sha "$OUT/stickboot/stick/txupdate.zip")"
		echo "reboot-recovery        $(sha "$OUT/stickboot/stick/hy300-linux/reboot-recovery")"
		echo "root filesystem        $(sha "$OUT/rootfs/root.ext4")  root.ext4"
		echo "signing certificate    serial $CERT_SERIAL, sha256 $(sha "$OUT/keys/testkey.x509.pem")"
		echo "Debian packages        see out/rootfs/manifest.txt"
	} > "$OUT/BUILD-INFO.txt"
	say "done"
	cat "$OUT/BUILD-INFO.txt"
	echo
	echo "Write out/hy300-usb-linux.img.xz to a USB stick of 8 GB or more: scripts/write-stick.sh writes and"
	echo "checks it from a terminal (macOS, Linux); balenaEtcher reads the .xz directly too."
fi
