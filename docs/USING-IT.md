# Using it

[← Back to the front page](../README.md)

From an empty USB stick to the desktop, and back to Android. Something not going as described? See
[Troubleshooting](TROUBLESHOOTING.md).

To use the desktop you need a keyboard, a mouse and a small USB hub. The projector has one USB socket, so the stick, the
keyboard and the mouse all go on the hub. Plugging the hub in while Android runs has not been tried yet.

## 1. Write the stick

You need a USB stick of 8 GB or more. **Everything on it is erased.**

1. Download `hy300-usb-linux.img.gz` from [Releases](../../../releases). There is no need to unpack it.
2. Open [Raspberry Pi Imager](https://www.raspberrypi.com/software/) or [balenaEtcher](https://etcher.balena.io), pick
   the file and your stick, and start.
   - In Raspberry Pi Imager the file goes under **Use custom**, at the end of the list of systems. If it offers to
     change any settings, say no.
3. Let the program finish checking the stick. If it says something does not match, write the stick again.

If Windows says you need to format the disk before you can use it, press **Cancel**. That is the Linux part of the
stick, which Windows cannot read.

On a Mac or a Linux computer there is also [a script for the terminal](BUILDING.md#writing-the-stick-from-a-terminal).

## 2. Start Linux

1. Start the projector **without the stick** and wait for Android's home screen. Give it another minute.
2. Plug the stick in. If you use a hub, put the stick, the keyboard and the mouse on it first, then plug the hub in.
   Only ever have one of these sticks plugged in: a start switches off only the stick it uses.
3. Wait about two and a half minutes. This is what you see:

   | On the wall | What is happening |
   |---|---|
   | **System update** | Android has found the stick |
   | **Installing system update** | the Linux kernel is being put in place. **Do not switch the projector off now** |
   | a restart, then the desktop | Linux is running from the stick |

4. **Leave the stick in for at least two minutes after the desktop appears.** In that time Linux finishes putting
   Android's own recovery software back, checks it, and makes the stick ready for next time.

Every start goes like this, not only the first. The first time, the stick also takes a copy of your projector's own
recovery software (about 113 MB). That is the copy Linux puts back each time.

If the power goes while it says **Installing system update**, switch the projector on again with the stick still in.
Either it says **Installing system update** once more and carries on into Linux, or Android starts. If it is Android,
follow [A start was cut short](TROUBLESHOOTING.md#a-start-was-cut-short).

## 3. Get Android back

This is for a projector that does not have Linux installed on it. If yours does, see
[Going back to Android](INSTALLING.md#going-back-to-android).

1. Make sure the desktop has been up for two minutes. If you have just saved something, wait another ten seconds.
2. Pull the stick out. The projector restarts into Android by itself.

Switching it off at the wall and starting it without the stick does the same. (At the wall, because the remote's power
button does nothing while Linux is running.) **Back to Android** in the menu says the same in a window. It changes
nothing, unless you have [installed Linux on the projector](INSTALLING.md).

## Wi-Fi

Open the menu and pick **Wi-Fi**. It lists the networks nearby, the 12 strongest: type the number of yours, or its name if it is not in the list (a hidden network never is), then its password. It says
**Connected** when it has worked, and the projector joins that network by itself from then on.

<p align="center">
  <img src="media/wifi.png" alt="The Wi-Fi window with a numbered list of networks, asking for a number or a name" width="70%">
  <br>
  <sub>The Wi-Fi window on the projector. The names are examples.</sub>
</p>

- The password is not shown as you type it.
- The keyboard starts with the US layout. If yours is different, change that first: in the menu open Settings,
  Keyboard, Layout, switch off **Use system defaults**, select the US entry, press Edit and choose yours.
- A key made from the password is saved on the stick, and nowhere else.
- In a terminal, `hy300-wifi` does the same and `hy300-wifi status` shows the connection and the projector's address.

## The HDMI input

Open the menu and pick **HDMI input** to see what is plugged into the projector's HDMI socket, full-screen. Esc, q or
the remote's back button closes it. It takes up to 1920x1080 and follows the source when the resolution changes. There
is no sound from HDMI yet.

In a terminal, `hy300-hdmi` does the same and `hy300-hdmi status` says what the input sees. The picture has been tried
on a projector with Linux installed, not yet on a start from the stick.

## The projector's desktop on another computer

In a terminal, `hy300-vnc-password` sets a password and turns on screen sharing (VNC), so you can see and control the
projector from another computer on your network.

- On a Mac: in the Finder choose Go, Connect to Server and enter `vnc://hy300.local`.
- Elsewhere: give a VNC viewer the address `hy300.local`.
- If that name is not found, use the address that `hy300-wifi status` shows, for example `vnc://192.168.1.23`.

Screen sharing comes back at every start. To turn it off, delete `/etc/hy300/vnc/passwd` and restart. Read the
[security notes](../README.md#security-notes) before you turn it on.

## The clock

The projector has no clock battery, so the time is wrong until Wi-Fi connects. After that it shows UTC until you set
your time zone: right-click the clock, Properties.

## Heat

If the chip gets hotter than 75 °C, Linux turns the lamp off and lights it again once the chip is below 65 °C, so give
it a few minutes. If it still reaches 80 °C, the projector stops and stays dark until you switch it off at the wall,
wait a minute and switch it on again. The fan normally keeps it under that: 71 °C is the hottest it
has been seen, after opening the web browser several times in a row. In a hot room it may get to 75.
