<p align="center">
  <img src="docs/media/projector.jpg" alt="An HY300 projector: a white tube on a round stand, its lens lit, with a USB stick marked LINUX lying beside it" width="100%">
</p>

<h1 align="center">Linux on the HY300 projector</h1>

<p align="center">
  <b>Turn a cheap Android projector into a Linux computer, straight off a USB stick.</b><br>
  Nothing to solder, no case to open, no cable to a computer.<br>
  Pull the stick out and it is the same Android projector it was before.
</p>

<p align="center">
  <a href="#licence"><img alt="Licence: GPL-2.0" src="https://img.shields.io/badge/licence-GPL--2.0-blue"></a>
  <a href="docs/HOW-IT-WORKS.md#the-hardware"><img alt="Linux 6.18, Debian 13" src="https://img.shields.io/badge/Linux%206.18-Debian%2013-blue"></a>
  <a href="#will-it-work-on-mine"><img alt="Board: TXCZ with the RK3326S chip" src="https://img.shields.io/badge/board-TXCZ%20%C2%B7%20RK3326S-informational"></a>
  <a href="#what-works"><img alt="Tested on one projector so far" src="https://img.shields.io/badge/tested%20on-1%20projector-yellow"></a>
  <a href="docs/HOW-IT-WORKS.md#what-it-changes-on-your-projector"><img alt="Android stays" src="https://img.shields.io/badge/Android-stays-brightgreen"></a>
</p>

The HY300 is one of those cheap mini projectors that runs Android. This project lets it run an ordinary Linux desktop
instead: a web browser, a file manager, a terminal, and whatever else you install (the stick's Linux has about 1 GB of room).

<table>
<tr>
<td align="center" width="50%"><img src="docs/media/desktop.png" alt="The desktop with its menu open: Web Browser, Wi-Fi, HDMI input, File Manager, Terminal, Back to Android" width="100%"><br><b>The desktop</b><br><sub>everything you need is at the top of the menu</sub></td>
<td align="center" width="50%"><img src="docs/media/browser.png" alt="Firefox showing the Wikipedia page about projectors" width="100%"><br><b>The web</b><br><sub>Firefox, over the projector's own Wi-Fi</sub></td>
</tr>
<tr>
<td align="center" width="50%"><img src="docs/media/wifi.png" alt="The Wi-Fi window with a numbered list of networks" width="100%"><br><b>Joining a network</b><br><sub>type its number, then the password (example names)</sub></td>
<td align="center" width="50%"><img src="docs/media/terminal.png" alt="A terminal showing the board, Linux 6.18.65, Debian 13, the memory and the tilt sensor" width="100%"><br><b>Under the bonnet</b><br><sub>mainline Linux and plain Debian</sub></td>
</tr>
</table>

<p align="center"><sub>Screenshots taken on the projector, at its own 1024x600. The picture at the top is a computer drawing; sellers
use more than one case, so yours may look different.</sub></p>

## Start here

| Read this | For |
|---|---|
| [Will it work on mine?](#will-it-work-on-mine) | "HY300" is several different projectors. This runs on one of them |
| [Quick start](#quick-start) | From an empty stick to the desktop and back, in six steps |
| [Using it](docs/USING-IT.md) | The same steps in detail, then Wi-Fi, HDMI, screen sharing, and getting Android back |
| [Troubleshooting](docs/TROUBLESHOOTING.md) | Nothing happens, a dark wall, a start that was cut short |
| [How it works](docs/HOW-IT-WORKS.md) | What happens at each start, and what it changes on the projector |
| [Building the image](docs/BUILDING.md) | One command, from a clean checkout |
| [Installing it for good](docs/INSTALLING.md) | Linux in Android's place, without the stick, and the way back. Not without risk |

## Will it work on mine?

| Your projector | Will it work? |
|---|---|
| **TXCZ** board, **Rockchip RK3326S** chip, **Android 12** | **Yes.** This is the one it is made for. The projector's own software just says RK3326 |
| TXCZ board, older RK3326 chip | Not tried, and the stick cannot tell this chip from the newer one. Most likely a dark wall: pull the stick out and Android is back |
| Allwinner H713 chip | Not with this project. It is a different machine in the same case, and it has a Linux project of its own: [well0nez/allwinner-h713-linux](https://github.com/well0nez/allwinner-h713-linux) |

**Not sure which one you have? You don't have to open it. Plug the stick in:** on the wrong board nothing is written to
the projector.

- Most of the others will not react at all, because only this version's Android looks for the stick.
- One that reacts but has a different board is not changed either, but it may stop at a page of small text with a menu.
  **Don't pick anything there**, because one entry erases your apps. Take the stick out, switch the projector off at the
  wall and on again, and Android is back.

## Quick start

You need the projector, a computer and a **USB stick of 8 GB or more, which gets erased**. To use the desktop you also
need a keyboard, a mouse and a small USB hub. The projector has one USB socket, so the stick, the keyboard and the mouse
all go on the hub, from the start. (Plugging the hub in while Android runs has not been tried yet: see
[What works](#what-works).)

Please read [Is it safe for my projector?](#is-it-safe-for-my-projector) before you start.

1. **Download** `hy300-usb-linux.img.gz` from [Releases](../../releases). There is no need to unpack it.
2. **Write it to the stick** with [Raspberry Pi Imager](https://www.raspberrypi.com/software/) (the file goes under **Use
   custom**; say no to changing any settings) or [balenaEtcher](https://etcher.balena.io).
3. **Start the projector without the stick.** Wait for Android's home screen, and give it another minute.
4. **Plug the stick in** (or the hub, with the stick on it). Android says **System update**, then **Installing system
   update**. The desktop is there after
   about two and a half minutes. **Do not switch the projector off in between.**
5. **Leave the stick in for at least two minutes more.** In that time Linux finishes putting Android's own recovery
   software back, checks it, and makes the stick ready for next time.
6. **Back to Android?** Pull the stick out. The projector restarts by itself.

Nothing happened within a minute? Pull the stick out and push it back in, twice if need be.

> **If a start had begun (Android said System update) and you then pulled the stick or lost power before step 5 was
> over,** let Android run for ten minutes without any stick before you try again. [Why, and what to do next](docs/TROUBLESHOOTING.md#a-start-was-cut-short).

The whole walk-through, with every message you will see: [Using it](docs/USING-IT.md).

## What works

Tested on one projector so far (RK3326S chip, TXCZ board).

| | State | Notes |
|---|---|---|
| Starting from the stick, Android back when it is pulled | **Works** | Linux puts Android's own recovery back about a minute after it starts, and compares it byte for byte |
| Desktop and graphics | **Works** | 1024x600, with graphics acceleration |
| Wi-Fi | **Works** | about 55 Mbit/s in a plain download test, run with Linux installed |
| Speaker | **Works** | |
| Fan and lamp | **Works** | |
| Remote control | Partly | arrows, OK, back and menu work. Power, home and three more buttons do nothing yet. Volume and mute change the volume when a test tool sends the keys, but nobody has pressed the remote's own buttons since the volume control went in |
| HDMI input | Partly | picture up to 1920x1080, tried with a Linux laptop and a Mac, no sound yet. The picture was tried on a projector with Linux installed, with the kernel started from memory; not yet on a start from the stick |
| Screen sharing (VNC) | **Works** | off until you set a password |
| Keyboard and mouse | **Works** | wireless ones, straight in the socket and through a USB hub |
| Stick, keyboard and mouse on one USB hub | Partly | Linux starts from a stick on the hub on a projector it is installed on, and the keyboard and mouse work beside it. Plugging the hub into a projector that runs Android has not been tried yet |
| Bluetooth | Not tested | it finds devices nearby (`bluetoothctl` in a terminal). Pairing and speakers have not been tried, and there is no desktop tool yet |
| Picture upside down for a ceiling mount | Not tested | `hy300-tilt watch` should turn it over. The tilt sensor reads right with the projector the right way up |
| Switching off when too hot | Not tested | set to act at 75 and 80 °C. The hottest it has been is 71 °C, after opening the web browser several times in a row |
| Clock without Wi-Fi | No | the projector has no clock battery |
| Installed on the projector, in Android's place | **Works** | installed, started three times by itself and turned back into Android, on one projector. It erases Android's apps and data. [Read this first](docs/INSTALLING.md) |

It is a small computer: four slow cores and 1 GB of memory. The web browser took 30 seconds to open and
44 to show its first page.

## Is it safe for my projector?

- **Android stays.** The bootloader, Android itself, your apps and your files are not touched. (That is for running from the
  stick. [Installing Linux on the projector](docs/INSTALLING.md) erases your apps and files.)
- **Two small things are written at each start and put right again:** the partition Android uses to install updates, and
  a "start this next" message. [The details](docs/HOW-IT-WORKS.md#what-it-changes-on-your-projector).
- **The stick checks the board first** and stops if it is not the TXCZ board. It cannot tell the older RK3326 chip from
  the RK3326S: see [the table above](#will-it-work-on-mine).
- **There is still a risk.** It has been tested on one projector. The main thing to avoid is a start that is cut
  short: don't switch off while it starts, follow step 5, and wait the ten minutes if it goes wrong.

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

## Helping

- **Tried it on your projector?** Fill in [the short form](../../issues/new/choose), whether it worked or not. One tested
  projector is not many, and a "nothing happened" with the seller's name helps the next owner.
- **Pull requests** are welcome. Sound over HDMI, the remote's missing buttons and a Bluetooth tool are the obvious gaps.
  [The tests](docs/BUILDING.md#testing-without-a-projector) run without a projector.

## The other HY300

Many projectors sold as HY300 have an **Allwinner H713** chip instead of the Rockchip one. These projects are for those, and
nothing here will run on them:

- [well0nez/allwinner-h713-linux](https://github.com/well0nez/allwinner-h713-linux): Linux for H713 projectors, several HY300
  versions among them. It replaces the projector's Android, so read its notes first.
- [cstenger/allwinner-h713-mainline](https://github.com/cstenger/allwinner-h713-mainline): an open boot chain and Debian for
  the H713, on the HY200 board.

## Who made this

[Cam Smith](https://github.com/camdsmith) and Claude, Anthropic's AI model. Cam did the hardware work and the testing at the
projector. Claude wrote the code, the tests and these guides with him.

## Licence

GPL-2.0, see `LICENSE`.

The Seekwave driver is built from its own GPL-2.0 source
([retro98boy/swt6621s](https://github.com/retro98boy/swt6621s)). Its firmware files are Seekwave's
binaries. That repository ships them without a licence of their own, and the build copies them into
the image as they are. The Linux kernel, Debian and Xfce keep their own licences.
