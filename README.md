<p align="center">
  <img src="docs/media/projector.jpg" alt="An HY300 projector: a white tube on a round stand, its lens lit, with a USB stick marked LINUX lying beside it" width="100%">
  <br>
  <sub>A computer drawing, not a photo. Sellers use more than one case, so yours may look different.</sub>
</p>

<h1 align="center">Linux on the HY300 projector, from a USB stick</h1>

The HY300 is one of those cheap mini projectors that runs Android. This project lets it run an
ordinary Linux desktop instead, straight off a USB stick.

You don't solder anything, you don't open the case and you don't need a cable to a computer. You
write one image to a USB stick, start the projector and plug the stick in. Pull the stick out and it is
the same Android projector it was before.

<p align="center">
  <img src="docs/media/desktop.png" alt="The Xfce desktop with its menu open: web browser, file manager, terminal, settings" width="70%">
  <br>
  <sub>The desktop on the stick, at the projector's own 1024×600. For this screenshot the stick's system was run on a computer.</sub>
</p>

> This has been tested on one projector so far. The stick checks what it is running on before it
> changes anything, but please read this page to the end before you try it. If you do try it, tell me how it
> went: there is a short form under [Issues](../../issues/new/choose).

## Will it work on mine?

Not on every one. "HY300" is the name on the case, and several quite different projectors are sold
in it.

This works on the version with a **Rockchip RK3326S** chip (the projector's own software just says
RK3326), on the board the firmware calls **TXCZ**, running **Android 12**. A TXCZ board with the older
RK3326 has not been tried. The stick does not check for it, and the wall would most likely stay dark: pull
the stick out and Android is back. The version with an Allwinner H713 chip is a different machine inside,
and this will not run on it.

You don't have to open the projector to find out which one you have. Plug the stick in: on the
wrong projector nothing is written to it. Most will not react at all, because only this version's
Android looks for the stick. One that reacts but has a different board is not changed either, but the
wall may then stop at a page of small text with a menu (Android's own recovery). Don't pick anything
there, because one entry erases your apps: take the stick out, switch the projector off at the wall and on
again, and Android is back. The stick usually holds a note saying why in `hy300-linux/stickboot-last.log`.

## What you need

- The projector.
- A USB stick, 8 GB or bigger. Everything on it gets erased. Only ever have one of these sticks plugged in:
  a start switches off only the stick it uses.
- A computer to write the stick with.
- A small USB hub, a keyboard and a mouse. The projector has only one USB socket and the stick is
  in it, so the stick, the keyboard and the mouse all go on the hub. (The hub is the one part of
  this that has not been tested yet. See [What works](#what-works-and-what-doesnt).)

## How to use it

1. Download `hy300-usb-linux.img.gz` from the [Releases](../../releases) page. You don't have to unpack
   it. You can also [build it yourself](#build-it-yourself).
2. Write it to the stick with [Raspberry Pi Imager](https://www.raspberrypi.com/software/) or
   [balenaEtcher](https://etcher.balena.io). In Raspberry Pi Imager, pick **Use custom** at the end of the
   list of systems, then the file; if it offers to change any settings, say no. Let the program finish
   checking the stick. If it says that something does not match, write the stick again. If Windows says
   that you need to format the disk before you can use it, press Cancel: that is the Linux part of the
   stick, which Windows cannot read. (On a Mac or a Linux computer there is also
   [a script for the terminal](#writing-the-stick-from-a-terminal).)
3. Start the projector as you normally would, without the stick, and wait for Android's home screen. Give it
   another minute, then plug the stick in.
4. Wait. Android says **System update**. The projector restarts and says **Installing system
   update**, then restarts once more into Linux. It takes about two and a half minutes from the
   stick going in to the desktop. **Do not switch the projector off while it says Installing
   system update.** If the power does go at that moment, switch the projector on again with the stick still
   in. Either it says **Installing system update** once more and carries on into Linux, or Android starts:
   then follow the two steps under "If a start is cut short" below.
5. Leave the stick in for at least two minutes after the desktop appears. In that time Linux makes sure that
   Android has its own recovery software back, and makes the stick ready for next time.

If nothing happens within a minute of plugging the stick in, pull it out and push it back in, twice if need
be. Android's updater only reacts at the moment a stick goes in, and only once it is running itself. It misses
a stick that was already in when the projector was switched on, or that goes in too early. If a freshly written
stick still does nothing after a few tries, yours is most likely a different version.

Every start from the stick goes like this, not only the first.

**If a start is cut short** (you pulled the stick or switched off before those two minutes were over, or
Linux did not come up), the stick stays switched off and Android ignores it. Then:

1. Take the stick out, start Android and **leave it running for ten minutes**. It may have to repair its own
   recovery software, and it does that in this time. A stick that is switched on makes the projector
   restart, and a restart in the middle of that repair could leave a projector that no longer starts. So
   do this even if you write the stick again or take another one: a freshly written stick is switched on
   from the start.
2. Put the stick in a computer, open the small partition (`HY300STICK`) and rename
   `txupdate-pending.zip` to `txupdate.zip`. (Windows may hide the `.zip`. If you see only
   `txupdate-pending`, rename it to `txupdate`.)

If the file is called `txupdate-stopped-...zip`, the stick refused to go on:
`hy300-linux/stickboot-last.log` says why, and the same two steps let you try again. The wall may show the
page of small text described [above](#will-it-work-on-mine) after a refusal: take the stick out, and
switching off at the wall and on again brings Android back.

The first time, the stick also takes a copy of your projector's own recovery software (about 113 MB).
That is the copy Linux puts back each time.

### Getting back to Android

Wait until the two minutes of step 5 are over. If you have just saved something, wait ten seconds as well,
because Linux writes to the stick with a short delay. Then pull the stick out. The projector restarts into
Android by itself. Switching it off at the wall and starting it without the stick does the same. (At the
wall, because the remote's power button does nothing while Linux is running.)

### Wi-Fi

Open a terminal and type `hy300-wifi`. It asks for your network's name and password, and says `Connected`
and the projector's address when it has worked. A key made from the password is saved on the stick, and
nowhere else.

The keyboard starts with the US layout, and the password is not shown as you type it. If your keyboard is
a different one, change that first: in the menu open Settings, Keyboard, Layout, switch off **Use system
defaults**, select the US entry, press Edit and choose yours.

### Installing it on the projector (experimental)

Linux can also be copied onto the projector's own storage, so it starts with no stick in and the
USB socket is free for a keyboard or mouse. Start from the stick, open a terminal and run
`hy300-install`.

- It erases Android's apps and settings on that projector. Android itself and the bootloader are
  not touched.
- After it, every start is Linux. If the stick is in at power-on, the projector starts from the
  stick instead, so keep the stick: it is the way in if the installed system ever fails to start.
- Before you install, copy the two `stock-recovery-...` files from the stick's `hy300-linux` folder to a
  computer. They are your projector's own recovery software, and the way back to Android needs them. The
  installed system keeps a copy too, but writing a new image to the stick with balenaEtcher or Raspberry Pi
  Imager erases the ones on the stick.
- `hy300-android` brings Android back: it puts Android's own recovery back and has it reset its
  data, so Android starts as new and the installed Linux is gone. **That has been done once, on
  one projector, with an earlier version of the script.** Since then the order of its steps has changed, so
  that a power cut does less harm, and the new order has only been tried on a computer.
- While `hy300-android` runs, do not switch the projector off, and if you started from the stick, leave the
  stick in until it says to take it out. If it fails, the projector may not start at all, and a USB cable to
  a computer and Rockchip's tools may not be enough to bring it back: the one time the test projector was
  stuck in a similar way, it did not answer over USB. **Only install if you could live with losing it.**

### Using it from another computer

`hy300-vnc-password` sets a password and turns on screen sharing (VNC), so you can see and control the
projector's desktop from another computer on your network. On a Mac, choose Go, Connect to Server in the
Finder and enter `vnc://hy300.local`; elsewhere give a VNC viewer the address `hy300.local`. If that
name is not found, use the address that `hy300-wifi status` shows, for example `vnc://192.168.1.23`.
Screen sharing comes back at every start; to turn it off, delete `/etc/hy300/vnc/passwd` and restart.
Read the [security notes](#security-notes) before you turn it on.

### If it gets too hot

If the chip gets hotter than 75 °C, Linux turns the lamp off and lights it again once the chip is below
65 °C, so give it a few minutes. If it still reaches 80 °C, the projector stops and stays dark until you
switch it off at the wall, wait a minute and switch it on again. The fan normally keeps it well under
that.

## What works and what doesn't

Tested and working, on one projector (RK3326S chip, TXCZ board):

- starting Linux from the stick, and getting Android back by pulling it out
- Linux putting Android's own recovery back while it starts: done about a minute after the kernel started, and
  compared byte for byte
- the desktop on the projector's own picture (1024×600), with graphics acceleration
- Wi-Fi. The Wi-Fi chip's connection to the processor runs the way Android sets it up (four
  data lines at 100 MHz; at first it used one line at 25 MHz), and a plain download test went
  from about 20 Mbit/s to about 55. Starts from the stick come up in that fast mode; the
  download test itself was run with the kernel started from RAM on a projector with Linux
  installed
- sound from the built-in speaker: a test recording was played through it and heard
- screen sharing (VNC)
- the fan and the lamp
- the remote control: arrows, OK, back, menu
- installed on the projector's own storage (with an earlier version of `hy300-install`): starts with no
  stick, and from the stick if one is in
- the HDMI input: `hy300-hdmi` (or "HDMI input" in the menu) shows what is plugged into the
  HDMI socket, full-screen. Tried with a Linux laptop and a Mac as the source, at 1920x1080
  (60, 50 and 30 frames a second) and 1280x720; it follows the source when the resolution
  changes. Those picture tests were done with the kernel started from RAM on a projector with
  Linux installed. On a start from the stick the driver loads and `hy300-hdmi status` answers,
  but no source has been plugged in on a stick start yet. Sound from HDMI is not done. The
  largest picture it takes is 1920x1080, and that is the largest it offers a source

Should work, but not tested yet:

- `hy300-install` writing the kernel to the projector itself: this is new and has only been tried on a computer
- the heat limits: the hottest the chip has been seen at is 63 °C, so neither the 75 °C lamp cut-out nor the
  80 °C stop has had to act
- volume: the panel has a volume control, and volume and mute key presses change it. That was
  tested with key presses sent by a test tool. The remote's volume and mute buttons send the
  same keys, but nobody has pressed them since the volume control went in
- Bluetooth: the radio scans and finds nearby devices (`bluetoothctl` in a terminal). Pairing has not
  been tried, there is no desktop tool for it yet, and no speaker or headphones have been tried either
- a keyboard and a mouse through a USB hub (a wireless keyboard and mouse receiver plugged
  straight into the socket works, on a projector with Linux installed)
- turning the picture over for a ceiling mount: the tilt sensor reads correctly with the
  projector the right way up (`hy300-tilt` in a terminal), and `hy300-tilt watch` turns the
  picture over when it reads upside down, but no projector has been turned over to try it

Not working yet:

- sound from the HDMI input (see `linux/hdmiin/`)
- the remote's power and home buttons and three of its other buttons
- the clock, until Wi-Fi connects (the projector has no clock battery). After that it shows UTC until
  you set your time zone: right-click the clock, Properties

Under the bonnet it is mainline Linux 6.18, Debian 13 and the Xfce desktop, with the panfrost
driver for the Mali-G31 graphics chip and a Seekwave SWT6621S for Wi-Fi.

## What it changes on your projector

Very little, and nothing that stays.

- At each start, the Linux kernel is written into the projector's `recovery` partition (the part Android
  uses to install updates) and read back to check it. As soon as Linux runs, it writes Android's own
  recovery back there, from the copy on the stick, and checks that too. By about the time you see the
  desktop, everything is as it was. If a start is cut short before that, Android repairs its recovery by
  itself the next time it runs, which takes a few minutes.
- To hand over, Android sets a "start recovery next" message at the start of the `misc` partition.
  It is cleared again on the way into Linux, so the next start with no stick is Android.
- Nothing else is touched: not the bootloader, not Android (`boot`, `system`, `vendor`), not your
  apps or your files.

(`hy300-install` changes more: see [Installing it](#installing-it-on-the-projector-experimental).)

## Security notes

**The projector.** Its Android accepts update files signed with a key that has been public for
years, and it installs them from a USB stick without asking. That is how this project gets in. It
also means anyone who can plug a stick into your projector can run whatever they like on it. The same
updater looks for updates online, and its code can install one without asking if the maker's server says so. The
stock Android comes with some apps you may not want, too. Think about both before you put the
projector on your home network.

**Screen sharing.** Once you have set a password, VNC is open to every device on your network. VNC
passwords are short (8 characters at most) and the connection is not encrypted, so only use it on a
network you trust. Remote login (ssh) is off unless you build the image yourself with your own key,
and it never accepts passwords.

**The desktop.** It has no login, and everything you start on it, the web browser included, runs with full
rights over the system. Use it to watch and try things, not for banking or passwords that matter.

## How it works

1. The projector's Android has a USB updater (`txcz_ota`) that watches for a stick. If it finds a
   `txupdate.zip` signed with a key it trusts, it installs it without asking: it sets a "start
   recovery next" message in `misc` and restarts. The key it trusts is the test key from
   Rockchip's Android SDK, whose private half has been public for years
   ([more below](#the-signing-key)), so anyone can sign a package for it.
2. Android's recovery runs the package (`linux/usbinstall/hy300-stickboot.sh`) as root. The package
   checks the board, finds the stick, saves the projector's recovery the first time and clears the
   message, so that the next start is Android if anything goes wrong from here. Then it writes the Linux
   kernel into `recovery` and reads it back. The board check is the firmware's name, the board's name,
   its fan line, and that the projector's own settings run the Wi-Fi chip's pins at 1.8 V. This Linux
   sets those pins to 1.8 V, and a wrong pin voltage can damage a processor, so a projector that says
   anything else is left alone.
3. Before that write the package also renames itself to `txupdate-pending.zip`, so it cannot run twice
   in a row. After the write it restarts once into `recovery` through the chip's boot-mode register. It
   does not use Android's `reboot recovery` command. That command leaves a boot message behind that
   would send every later start to recovery.
4. The projector's own bootloader starts the Linux kernel from `recovery`, with this project's device
   tree. The startup script (`linux/initramfs/init`) switches the USB socket to host mode, finds the Linux
   partition on the stick (ext4, labelled `HY300LINUX`) and starts the desktop.
5. The kernel is in memory now, and `recovery` is not needed any more. So the first thing the startup script
   does with the stick is to switch the package off, if it is still on, and to write Android's own recovery
   back and read it back to check it (`linux/initramfs/hy300-give-back`). Android would put its recovery back
   by itself too, in the first minutes of its next start. But a stick that is plugged in at that moment makes
   Android restart in the middle of that write, with orders to start recovery, and the projector would then
   go to a half-written recovery at every start. This way Android finds nothing to repair. If Linux cannot
   start its desktop, it still does this before it goes back to Android.
6. Once the desktop has been up for a minute, `hy300-stickboot-rearm` checks that `recovery` holds Android's
   own, byte for byte, and only then renames the package to `txupdate.zip` again. If a start fails before
   that, the projector comes up in Android with nothing to run, instead of going round in a loop. If
   somebody then renames the package while the Linux kernel is still in `recovery`, Android hands straight
   over to that kernel, without steps 2 and 3. Its startup script clears the message in `misc`, and step 5
   follows as usual.
7. If there is no stick after 90 seconds, or you pull it out while Linux is running, the projector
   restarts, and that means Android.

If the package refuses anything (the wrong board, a damaged file, something unexpected in
`recovery`), it renames itself to `txupdate-stopped-<date>.zip` and writes the reason to
`hy300-linux/stickboot-last.log` on the stick.

## Build it yourself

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

### Writing the stick from a terminal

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

### Testing without a projector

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

Use `hy300-build:x86` on an x86-64 host.

### The signing key

The projector trusts the test key from Rockchip's Android SDK (certificate serial
`92A528C773D7A141`, the one in the projector's `/system/etc/security/otacerts.zip`). The private
half of that key has been public for years in mirrors of the Rockchip SDK, under
`build/make/target/product/security/` (`testkey.pk8`, `testkey.x509.pem`).

`build-all.sh` downloads it from FriendlyELEC's public mirror at a fixed commit and checks both
files by sha256. The certificate is byte-identical to the projector's own. The key is not stored in
this repository.

## What's in the repository

| Path | What it is |
|---|---|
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
| `scripts/render-projector.py` | draws the picture at the top of this page, in Blender. The shape is built by eye after shop pictures, so do not measure from it |

## Licence

GPL-2.0, see `LICENSE`.

The Seekwave driver is built from its own GPL-2.0 source
([retro98boy/swt6621s](https://github.com/retro98boy/swt6621s)). Its firmware files are Seekwave's
binaries. That repository ships them without a licence of their own, and the build copies them into
the image as they are. The Linux kernel, Debian and Xfce keep their own licences.
