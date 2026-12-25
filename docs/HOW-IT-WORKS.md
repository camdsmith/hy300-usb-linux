# How it works

[← Back to the front page](../README.md)

What happens between plugging the stick in and seeing the desktop, what is written where, and why it is done in
that order.

## What it changes on your projector

Very little, and nothing that stays.

- At each start, the Linux kernel is written into the projector's `recovery` partition (the part Android
  uses to install updates) and read back to check it. As soon as Linux runs, it writes Android's own
  recovery back there, from the copy on the stick, and checks that too. About a minute after Linux starts,
  shortly after the desktop appears, everything is as it was. If a start is cut short before that, Android repairs its recovery by
  itself the next time it runs, which takes a few minutes.
- To hand over, Android sets a "start recovery next" message at the start of the `misc` partition.
  It is cleared again on the way into Linux, so the next start with no stick is Android.
- Nothing else is touched: not the bootloader, not Android (`boot`, `system`, `vendor`), not your
  apps or your files.

(`hy300-install` changes more: see [Installing it](INSTALLING.md).)

## From the stick to the desktop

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

## The signing key

The projector trusts the test key from Rockchip's Android SDK (certificate serial
`92A528C773D7A141`, the one in the projector's `/system/etc/security/otacerts.zip`). The private
half of that key has been public for years in mirrors of the Rockchip SDK, under
`build/make/target/product/security/` (`testkey.pk8`, `testkey.x509.pem`).

`build-all.sh` downloads it from FriendlyELEC's public mirror at a fixed commit and checks both
files by sha256. The certificate is byte-identical to the projector's own. The key is not stored in
this repository.

## The hardware

Under the bonnet it is mainline Linux 6.18, Debian 13 and the Xfce desktop, with the panfrost
driver for the Mali-G31 graphics chip and a Seekwave SWT6621S for Wi-Fi.

The Wi-Fi chip's connection to the processor runs the way Android sets it up: four data lines at 100 MHz. At first
it used one line at 25 MHz, and a plain download test went from about 20 Mbit/s to about 55. Starts from the stick
come up in the fast mode; the download test itself was run with the kernel started from RAM on a projector with Linux
installed.

The HDMI input is a chip of its own (RK628F); its driver has [its own page](../linux/hdmiin/README.md).
