# Installing it on the projector

[← Back to the front page](../README.md)

Linux can take Android's place: it is copied onto the projector's own storage and starts at every power-on, with no stick
in. The USB socket is then free for a keyboard and a mouse.

> **This is for people who could live with losing the projector.** Running from the stick changes nothing that stays.
> This does. It has been done on one projector so far.

## What changes

| Part of the projector | After installing | After going back |
|---|---|---|
| Android's apps, settings and data | **erased**, Linux lives there | empty: Android starts as new |
| `recovery` (what Android installs updates with) | the Linux kernel | Android's own again, from the copy on the stick |
| The "start this next" message | "start Linux" | clear: Android starts |
| Android itself (`boot`, `system`, `vendor`) | not touched | not touched |
| The bootloader | not touched | not touched |

## Before you start

1. Use Linux from the stick for a while first. If something does not work on your projector, installing will not fix it.
2. **Keep the stick.** It is the way in if the installed system ever fails to start, and the way back to Android.
3. **Save your projector's own recovery software.** Copy the two `stock-recovery-...` files from the stick's
   `hy300-linux` folder to a computer. The installed system keeps a copy too, but writing a new image to the stick with
   balenaEtcher or Raspberry Pi Imager erases the ones on the stick. After that, copy both files back into its `hy300-linux` folder.

## Installing

1. Start from the stick, and wait until the desktop has been up for two minutes.
2. In the menu open System and pick **Install on this projector** (or run `hy300-install` in a terminal). It says what
   it is about to do and waits until you type INSTALL.
3. Leave the projector on and the stick in until it says **done**. It takes about eight minutes, most of it copying.
   Your Wi-Fi settings and anything you saved on the stick's Linux come along.
4. Switch off at the wall, take the stick out and switch on. Linux starts from the projector.

**If the power goes in the middle,** switch on again with the same stick in:

- **Linux comes up:** install again.
- **Android comes up:** take the stick out and **let Android run for ten minutes before any stick goes in**, a freshly
  written one too. Then follow [A start was cut short](TROUBLESHOOTING.md#a-start-was-cut-short).

## Once it is installed

- **A stick that is in when the projector starts goes first.** That is how you get in if the installed Linux does not
  start. It works as long as the Linux kernel in the projector's `recovery` is whole. If that were ever damaged, neither
  the stick nor Android would start, and this guide has no way back from that.
- **Don't pick Install on this projector again.** It erases the installed Linux and everything saved in it. The desktop
  from the stick looks just like the installed one, so look before you type INSTALL.

## Going back to Android

**This erases the installed Linux and everything saved in it.** Copy what you want to keep first.

1. Switch off at the wall, put the stick in and switch on. Linux starts from the stick.
2. Pick **Back to Android** in the menu (or run `hy300-android` in a terminal). It says what it is about to do and waits
   until you type ANDROID. It takes less than a minute.
3. When it says **Done**, pull the stick out. The projector restarts into Android, which sets itself up as new. That first
   start takes longer than usual. If the wall stays dark, press the projector's power button once.

**If the power goes in the middle, the projector still starts.** At every moment either the Linux kernel is whole and
gets started, or Android gets started, and Android puts right whatever is missing: it formats an empty data area and
repairs its own recovery by itself. If it happens:

- **Linux comes up from the stick:** wait two minutes and pick Back to Android again. If it only tells you to pull the
  stick out, do that.
- **Android comes up:** take the stick out and let Android run for ten minutes before any stick goes in. The stick is
  switched off then: [how to switch it on again](TROUBLESHOOTING.md#a-start-was-cut-short).

## A newer version

Go back to Android first, then install from the new stick. A new stick on top of an older installed Linux starts with the
older kernel, and Wi-Fi may not work.

## How far this is tested

On one projector, with the scripts as they are here. Both were started with their command, not from the menu:

- installed from the stick: under eight minutes, and nothing was missing afterwards
- started three times from its own storage, once from the wall switch and twice by a restart
- restarted once with the stick in, on a USB hub: the stick went first. That has not been tried from the wall switch
- keyboard, mouse and Wi-Fi worked on the installed Linux
- turned back into Android: under a minute. Android then came up as new, after one press of the power button

On a computer, both scripts have had the power cut before every single command, and in the middle of writing `recovery`, more
than 300 times in all. By our check of what was left on the storage, the projector would have started every time. A power
cut in the middle has not been tried on a projector.
