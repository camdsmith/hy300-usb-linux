# Building the image yourself

[← Back to the front page](../README.md)

One command builds the stick image from a clean checkout:

```sh
./build-all.sh
```

It writes `out/hy300-usb-linux.img.gz`, with `out/SHA256SUMS` and `out/BUILD-INFO.txt` beside it.

You need Docker, `curl` and about 20 GB of free disk. It runs on Linux (x86-64 or arm64) and on a Mac
with a Docker engine. On an x86-64 Linux machine, install `qemu-user-static` first (`sudo apt install
qemu-user-static`), because the arm64 system is built under emulation there. If your Docker is Ubuntu's
own package (`docker.io`), also install `docker-buildx`. The script checks for both. A first build took
about 20 minutes on a Mac with Apple silicon, and just under two hours on a four-core x86-64 PC with
Ubuntu 22.04. It has not been tried on an arm64 Linux machine.

The steps, in order. `STEPS="kernel wifi rootfs package image"` runs only the ones you name.

| Step | What it builds |
|---|---|
| `kernel` | Linux 6.18.65 with the small patches in `linux/patches/`, and the device tree for the TXCZ board |
| `wifi` | The Seekwave SWT6621S Wi-Fi and Bluetooth driver and its firmware, from [retro98boy/swt6621s](https://github.com/retro98boy/swt6621s) |
| `rootfs` | Debian 13 (arm64) with the Xfce desktop, plus the settings and tools in `linux/rootfs/overlay/` |
| `package` | The image that goes into `recovery` (the kernel and the TXCZ device tree as an Android boot image), and the signed `txupdate.zip` |
| `image` | The finished stick image: a 1 GiB FAT32 partition holding the package, then the Linux partition (ext4, labelled `HY300LINUX`) |

Everything the build downloads is pinned and checked: the Debian base image by digest, the kernel
by its signature, and zig, the Wi-Fi driver and the signing key by sha256. The Debian packages are
whatever deb.debian.org has that day, and `out/rootfs/manifest.txt` lists the versions that went
in. So two builds do the same thing but are not byte-for-byte identical.

The image is packed as `.gz` although `.xz` would be smaller. balena's command line program (26.3.5), which writes
sticks with the same code as balenaEtcher, wrote a wrong stick from an `.xz` all three times it was tried, and a
right one from the `.gz`.

Options. Write them in front of the command, for example `WIFI_CONF=private/wifi.conf ./build-all.sh`:

- `AUTHKEY="ssh-ed25519 AAAA..."` puts one ssh public key in for root.
- `WIFI_CONF=/path/to/wpa_supplicant.conf` builds your Wi-Fi settings in, so the projector joins
  your network by itself. The file needs a network block with an `ssid=` and a `psk=` line;
  `scripts/wifi-settings.sh private/wifi.conf` asks for the network's name and password and
  makes one, holding a key worked out from the password and not the password. An image built
  with either option is yours alone: do not share it.
- `HY300_OTA_KEY=... HY300_OTA_CERT=...` uses your own copy of the test key instead of downloading
  it.

## Writing the stick from a terminal

```sh
scripts/write-stick.sh                         # the image in out/; it finds the stick and asks first
scripts/write-stick.sh some-image.img.gz       # another image
scripts/write-stick.sh --check IMAGE DISK      # only compare a stick with an image
```

It is made for macOS and Linux; it needs python3 and your password (sudo). It only accepts a
removable USB disk of 7 GB to 300 GB, never one the computer is using itself, shows the stick it
found and makes you type its name before anything is erased. After writing it reads the stick back
and compares it with the image, area by area. A Mac mounts the stick the moment the write ends and
changes a few sectors of the small partition's bookkeeping; the check allows for that and says so.

Writing over a stick you have already used: the first start saved a copy of your projector's own Android
recovery on the stick, as two files in `hy300-linux`: `stock-recovery-SERIAL.img` and
`stock-recovery-SERIAL.img.sha256`. If you have installed Linux on the projector, `hy300-android` uses
them when you run it from the stick. (The installed system keeps a copy of its own, and `hy300-android` finds
that one if the stick has lost them.) The script copies them to `~/hy300-saved-recovery`
on the computer before it writes and puts them back on the stick afterwards, checking them both times.
Raspberry Pi Imager and balenaEtcher do not: copy both files off the stick yourself before you use them,
and back into the stick's `hy300-linux` folder after.

`--check` is for a stick that has just been written. Linux writes to the stick at every start, so one
that has been started in a projector always differs, and so may one that was plugged into a Linux computer
that opens sticks by itself. The check then says NOT GOOD although nothing is wrong with the stick.

How far this is tested: on a Mac it has written a real stick, a 16 GB SanDisk, several times (3.9 GB in
about six minutes, read back and good). On a PC with Ubuntu 22.04 it has written the same stick with a saved
Android recovery on it: ten minutes, an exact match, and the saved recovery was back afterwards. In a virtual
machine with Debian 13 it refused the computer's own disk and a stick the computer was using.
`scripts/test-write-stick.sh` runs quick checks on stand-in files on either.

The other two programs have written that stick as well, on the same PC and from the command line (Raspberry Pi
Imager 2.1.0, balena's program 26.3.5). Both times it matched the image byte for byte. Their versions with windows
and buttons have not been tried.

## Testing without a projector

```sh
# the startup script, through every way a start can go (a folder stands in for the projector)
docker run --rm --network none -v "$PWD/linux:/src:ro" hy300-build:arm64 bash /src/initramfs/test-init.sh

# the finished kernel under QEMU: no stick, a stick with a tiny Linux on it, and one that cannot be read
# (needs qemu-system-aarch64 and cpio on this computer; about two minutes each)
linux/qemu-smoke.sh stick out/kernel/Image
linux/qemu-smoke.sh desktop out/kernel/Image
linux/qemu-smoke.sh broken out/kernel/Image

# the package script against stand-in partitions. It needs an Android recovery image of your own
# projector as stock.img: the stock-recovery-SERIAL.img from a stick you have used will do. For old.img
# change a copy of the image you built:
#   cp out/linux-recovery.img old.img && printf X | dd of=old.img bs=1 seek=5000000 conv=notrunc
docker run --rm --network none -v "$PWD/out/stickboot:/pkg:ro" -v "$PWD/linux/usbinstall:/src:ro" \
  -v "$PWD/stock.img:/stock.img:ro" -v "$PWD/old.img:/old.img:ro" hy300-build:arm64 sh /src/test-stickboot.sh

# the stick writer and the Wi-Fi settings script, on stand-in files (no stick, no password)
scripts/test-write-stick.sh

# putting Android's recovery back and making the stick ready for the next start, on small stand-ins, with
# the power cut before every single command
docker run --rm --privileged --network none -v /dev:/dev -v "$PWD/linux:/src:ro" hy300-build:arm64 bash /src/usbinstall/test-rearm.sh

# the same for installing on the projector's storage and going back to Android (a few minutes)
docker run --rm --privileged -v /dev:/dev -v "$PWD/linux:/src:ro" debian:trixie bash /src/usbinstall/test-install.sh

# hy300-wifi with the real network programs on a stand-in network
docker run --rm --privileged -v "$PWD/linux:/src:ro" debian:trixie bash /src/rootfs/test-wifi.sh
```

On an x86-64 computer use `hy300-build:x86` in these commands. The arm64 container is emulated there, and the two tests
that run the startup scripts in BusyBox's shell need a BusyBox that is not.

## What's in the repository

| Path | What it is |
|---|---|
| `README.md`, `docs/` | the front page and the guides; the pictures are in `docs/media/` |
| `build-all.sh` | the whole build, one command |
| `linux/build-docker.sh`, `linux/build.sh`, `linux/kernel.fragment` | the kernel build (runs in Docker) and the kernel's options |
| `linux/dts/rk3326-hy300-txcz.dts` | the device tree for the TXCZ board; `linux/dtb-allowlist.txt`, `check_dtb.py` and `check_pinvolt.py` stop the build if it switches on anything it should not |
| `linux/patches/` | small kernel patches (RK3326S temperature sensor, display, kexec) |
| `linux/initramfs/hy300-give-back` | puts Android's own recovery back, from memory, as soon as Linux has found the stick |
| `linux/initramfs/init` | the startup script, built into the kernel: the read-only storage, USB, the panel, the stick, the desktop, the heat limit, and the way back to Android when something is missing |
| `linux/rootfs/` | builds the Debian system; `overlay/` holds the desktop settings and tools (`hy300-wifi`, `hy300-install`, `hy300-android`, `hy300-hdmi`, `hy300-tilt`, the remote's key map) |
| `linux/usbinstall/` | the stick package: `hy300-stickboot.sh` (runs in the stock recovery), `reboot-recovery.c`, the builders and a desk test |
| `linux/wifi/` | builds the Seekwave Wi-Fi and Bluetooth driver |
| `linux/hdmiin/` | the HDMI input chip's driver (RK628F) and how it was tested |
| `scripts/` | tools for Android boot images and update zips, the stick image builder, and `write-stick.sh` and `wifi-settings.sh` for writing a stick and for a private image's Wi-Fi settings |
| `scripts/render-projector.py` | draws the picture on the front page, in Blender. The shape is built by eye after shop pictures, so do not measure from it |
