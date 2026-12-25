# Installing it on the projector (experimental)

[← Back to the front page](../README.md)

Linux can also be copied onto the projector's own storage, so it starts with no stick in and the USB socket is free for a
keyboard or mouse.

> **Only install if you could live with losing the projector.** Running from the stick changes nothing that stays. This
> does, and the way back can go wrong.

## What it does

- It erases Android's apps and settings on that projector. Android itself and the bootloader are not touched.
- After it, every start is Linux. If the stick is in at power-on, the projector starts from the stick instead. So keep
  the stick: it is the way in if the installed system ever fails to start.

## Installing

1. **Save your projector's own recovery software first.** Copy the two `stock-recovery-...` files from the stick's
   `hy300-linux` folder to a computer. The way back to Android needs them. The installed system keeps a copy too, but
   writing a new image to the stick with balenaEtcher or Raspberry Pi Imager erases the ones on the stick.
2. Start from the stick, open a terminal and run `hy300-install`.

An earlier version of `hy300-install` has been used on a projector and works. In this one the script writes the kernel
to the projector itself, and that part has only been tried on a computer.

## Going back to Android

Run `hy300-android`, or pick **Back to Android** in the menu. It says what it is about to do and waits until you type
ANDROID. Then it puts Android's own recovery back and has it reset its data, so Android starts as new and the
installed Linux is gone.

- **While it runs, do not switch the projector off.** If you started from the stick, leave the stick in until it says to
  take it out.
- **That has been done once, on one projector, with an earlier version of the script.** Since then the order of its steps
  has changed, so that a power cut does less harm, and the new order has only been tried on a computer.
- If it fails, the projector may not start at all, and a USB cable to a computer and Rockchip's tools may not be enough
  to bring it back: the one time the test projector was stuck in a similar way, it did not answer over USB.
