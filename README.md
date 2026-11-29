# HY300 projector: Linux from a USB stick

Run a real Linux desktop (mainline Linux 6.18, Debian 13, Xfce) on the cheap **HY300 mini
projector** from a USB stick. Android stays: take the stick out and it is the projector it was.

No soldering, no cables to a computer, no opening the case. Write one image to a USB stick, put it
in, switch on.

> Tested on one projector so far (see [Status](#status)). Read the whole page before you try it.

## Which projectors

Many different projectors are sold as "HY300". This only works on the one with a **Rockchip
RK3326 (or RK3326S)** chip on the board the firmware calls **TXCZ**, running **Android 12**
(build `rk3326_sgo`). Projectors with an Allwinner H713 chip, which are also sold as HY300, are a
different machine and are not supported.

You do not have to open anything to check: the stick checks for itself. If your projector is not
the right one, nothing is written, the package renames itself to `txupdate-stopped-…zip` and the
reason is in `hy300-linux/stickboot-last.log` on the stick.

## Use it

1. Get the image: download `hy300-usb-linux-….img.xz` from [Releases](../../releases), or build it
   yourself with one command (`./build-all.sh`, see [Build it yourself](#build-it-yourself)).
2. Write it to a USB stick of 8 GB or more with [balenaEtcher](https://etcher.balena.io) or
   Raspberry Pi Imager. Everything on the stick is erased.
3. Switch the projector off, put the stick in its USB socket, switch on, press power as usual.
4. Android starts and shows **System update**, restarts into its recovery (**Installing system
   update**), then restarts once more into Linux. About two and a half minutes to the desktop.
   On the very first run it also saves your projector's own recovery partition onto the stick
   (about 113 MB), so it can be put back if a write ever goes wrong.

**Back to Android:** pull the stick out (the projector restarts into Android), or switch off and on
without it.

**Keyboard and mouse:** the projector has one USB socket and the stick is in it. Use a small USB
hub (stick, keyboard and mouse all on the hub) or a Bluetooth keyboard.

**Wi-Fi:** open a terminal and run `hy300-wifi` (it asks for the network name and password; the
password stays on the stick). **Remote desktop:** `hy300-vnc-password` sets a VNC password and
starts the VNC server (see the [security note](#security-note) first).

**Heat:** if the chip reaches 80 °C, Linux switches the lamp off and parks the chip at once. The
projector then stays dark until you switch it off at the mains and on again. The fan normally keeps
it well below that.

## What it changes on the projector

- **The `recovery` partition only.** Each time you boot from the stick, our kernel is written into
  `recovery` and read back to check it. Android puts its own recovery back every time it starts
  (its own `install-recovery` service), so nothing stays changed.
- **The boot message** at the start of `misc` is cleared, as Android's recovery itself does after
  every update.
- **Nothing else.** The bootloader, `boot`, `system`, `vendor`, your apps and data are not touched.

## How it works

1. The firmware's USB updater (`txcz_ota`) watches for a stick. If the stick has a `txupdate.zip`
   that verifies against the firmware's update keys, it installs it **without asking**. Those keys
   are the publicly known Android test keys, so we can sign our own package.
2. The stock recovery runs our package (`linux/usbinstall/hy300-stickboot.sh`) as root. It checks
   the board, finds the stick, saves the projector's recovery on first use, writes our kernel into
   `recovery` and reads it back, clears the boot message, then **disarms itself**
   (`txupdate-pending.zip`) and restarts once into `recovery` through the chip's boot-mode register.
   It deliberately does not use `reboot recovery`: Android's init would then write a boot message
   that makes every later start go to recovery.
3. The projector's own bootloader starts our kernel from `recovery` with our device tree. Our
   startup (`linux/initramfs/init`) switches the USB socket to host mode, finds the stick's Linux
   partition (ext4, label `HY300LINUX`) and starts the desktop.
4. Once the desktop has run for a minute, Linux re-arms the package on the stick
   (`txupdate-pending.zip` back to `txupdate.zip`). So if a start ever fails to reach Linux, the
   projector lands in Android with nothing to run, instead of going round in a loop.
5. No stick within 90 seconds, or the stick pulled out while Linux runs: our startup restarts the
   projector, which is Android.

If the package refuses anything (wrong board, damaged file, unexpected recovery contents), it
renames itself `txupdate-stopped-…zip` and writes the reason to `hy300-linux/stickboot-last.log`.

## Security note

This firmware accepts update packages signed with publicly known test keys, and installs them from
a USB stick without asking. That is what makes this project possible, and it also means anyone
who can plug a stick into your projector can run their own code on it as root. The stock firmware
also ships with apps you may not want. Keep that in mind before you put the projector on your home
network.

On the Linux side: the VNC server (x11vnc, port 5900) listens on every network interface once you
have set a password, VNC passwords are at most 8 characters, and the session is not encrypted.
Use it only on a network you trust. ssh is off unless you build the image with your own key
(`AUTHKEY`, below); password logins are disabled.

## Status

Works, on one RK3326S TXCZ projector:

- the boot route above, and stick out = Android
- the Xfce desktop on the projector's panel (1024×600 LVDS), GPU acceleration (panfrost, Mali-G31)
- Wi-Fi (Seekwave SWT6621S, one data line for now) and Bluetooth
- USB host mode (stick, hub, keyboard, mouse), VNC, fan and lamp control, an 80 °C safety limit

Not yet:

- the infrared remote as an input device
- full-speed Wi-Fi (four data lines)
- audio has not been tested
- the projector's clock is not set until Wi-Fi is up (no battery-backed clock)

## Build it yourself

One command, from a clean checkout to the stick image:

```sh
./build-all.sh          # -> out/hy300-usb-linux.img.xz, out/SHA256SUMS, out/BUILD-INFO.txt
```

You need Docker (a Linux machine, x86-64 or arm64, or a Mac with a Docker engine), `curl` and about
20 GB of free disk. Everything else runs inside a pinned build container. On an x86-64 Linux host the
arm64 root filesystem is built under emulation: install `qemu-user-static` first (the script checks).
The first run takes an hour or more.

What it does, in order (`STEPS="kernel wifi rootfs package image"` runs a subset):

1. **kernel**: Linux 6.18.65 plus the small patches in `linux/patches/`, and the device trees. The
   kernel tarball's signature is checked against the pinned stable-kernel key.
2. **wifi**: the Seekwave SWT6621S Wi-Fi/Bluetooth driver and its firmware, from a pinned commit of
   [retro98boy/swt6621s](https://github.com/retro98boy/swt6621s) checked by sha256.
3. **rootfs**: Debian 13 with Xfce (arm64), with the settings and tools in `linux/rootfs/overlay/`.
4. **package**: the `recovery` image (our kernel and the TXCZ device tree as an Android boot image),
   then the signed `txupdate.zip`. The signing key is downloaded and checked (see [Signing](#signing)).
5. **image**: one MBR disk image: a 1 GiB FAT32 partition with the package, then the Linux root
   (ext4, label `HY300LINUX`).

Every download is pinned: the Debian base image by digest, zig by sha256, the kernel by signature,
the driver and the key by sha256. The Debian packages come from deb.debian.org on the day, and
`out/rootfs/manifest.txt` lists every version that went in. So builds are repeatable, but not
bit-for-bit identical: timestamps, filesystem IDs and that day's package versions differ.

Options: `AUTHKEY="ssh-ed25519 AAAA…"` puts one ssh public key in for root;
`HY300_OTA_KEY=… HY300_OTA_CERT=…` uses your own copy of the test key instead of downloading it.

### Desk tests (no projector needed)

```sh
# the kernel's startup paths under QEMU (needs qemu-system-aarch64 on the host)
CAP_TOKEN=hy300.cap=3600 QEMU_TEST=u3stick linux/qemu-smoke.sh out/linux-desk3/Image

# the package script against stand-in partitions. It needs an Android recovery image of your own
# projector as stock.img and an older recovery image of this project as old.img (neither is in the repo).
docker run --rm --network none -v "$PWD/out/stickboot:/pkg:ro" -v "$PWD/linux/usbinstall:/src:ro" \
  -v "$PWD/stock.img:/stock.img:ro" -v "$PWD/old.img:/old.img:ro" hy300-build:arm64 sh /src/test-stickboot.sh
```

(`hy300-build:x86` on an x86-64 host.)

### Signing

The firmware trusts the test key from Rockchip's Android SDK (certificate serial
`92A528C773D7A141`, the one in the projector's `/system/etc/security/otacerts.zip`). Its private
half has been public for years in Rockchip SDK mirrors under
`build/make/target/product/security/` (`testkey.pk8`, `testkey.x509.pem`). `build-all.sh` fetches
it from FriendlyELEC's public mirror at a fixed commit and checks both files by sha256; the
certificate is byte-identical to the projector's own. The key is not stored in this repository.

## Repository layout

| Path | What |
|---|---|
| `linux/build.sh`, `linux/build-docker.sh`, `linux/*.fragment` | kernel build (runs in Docker) |
| `linux/dts/rk3326-hy300-unit3.dts` | device tree for the TXCZ board ("unit 3" in the file names) |
| `linux/dts/rk3326-hy300-unit2*.dts` | trees for another RK3326 HY300 board (Q2707), not covered by this guide |
| `linux/patches/` | small kernel patches (RK3326S temperature sensor, display, kexec) |
| `linux/initramfs/init` | the startup that runs as PID 1: USB, stick, root filesystem, desktop, safety limits |
| `linux/rootfs/` | builds the Debian root filesystem; `overlay/` holds the desktop settings and tools |
| `linux/usbinstall/` | the stick package: `hy300-stickboot.sh` (runs in the stock recovery), `reboot-recovery.c`, builders, desk test |
| `linux/wifi/` | builds the Seekwave Wi-Fi/Bluetooth driver |
| `scripts/` | Android boot image and OTA zip tools, the stick image builder |
| `build-all.sh` | the whole build, one command |

## Licence

GPL-2.0 (see `LICENSE`). The Seekwave driver is built from its own GPL-2.0 source
(github.com/retro98boy/swt6621s). Its firmware files are Seekwave's binaries, which that repository
ships without a licence of their own; the build copies them into the image as they are. The Linux
kernel, Debian and Xfce keep their own licences.
