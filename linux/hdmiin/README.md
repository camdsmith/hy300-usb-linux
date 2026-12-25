# HDMI input

The projector's HDMI socket is an input. On the TXCZ board it goes to a Rockchip **RK628F** chip,
which turns HDMI into a camera signal (4-lane MIPI CSI-2) that the processor's camera interface
receives. Android uses it to show another device's picture. Mainline Linux has no driver for the
chip, so this folder holds one.

**It works:** `hy300-hdmi` shows another device's picture on the projector, up to 1920x1080.
Sound from HDMI is not done. What was tried is listed below.

## Where the code comes from

The files here are Rockchip's own driver, from their kernel tree:

- repository `github.com/rockchip-linux/kernel`, branch `develop-6.1`, folder
  `drivers/media/i2c/rk628/`, fetched on 23 Dec 2026 (branch head `77168c8d5ab8`)
- licence GPL-2.0, as marked in each file
- `compat/` holds the headers from the same tree that mainline does not have
  (`rk-camera-module.h`, `rk_hdmirx_config.h`, `rk_vendor_storage.h`, `rk-video-format.h`,
  `v4l2-controls_rockchip.h`), and a copy of the kernel's own `regmap-i2c.c`

The BT.1120 variant of the driver (`rk628_bt1120_v4l2.c`) is left out; this board uses CSI.

## What was changed to build it against mainline 6.18

- timers: `from_timer` and `del_timer_sync` became `timer_container_of` and `timer_delete_sync`
- the DV-timings and frame-interval calls moved from the video operations to the pad operations,
  with the pad and state arguments mainline expects
- the try-format helper is `v4l2_subdev_state_get_format`
- the I2C probe function takes one argument
- the audio codec's `get_dai_id` takes the extra `data` argument
- no `rk_hdmirx` class device (its sysfs files for audio rate, ARC and EDID are gone)
- Rockchip's `rockchip,camera-module-*` tree properties are optional
- `hpd_invert=0/1` on the module command line overrides `hpd-output-inverted` from the tree
- the picture format is reported as `UYVY8_1X16`, the name mainline uses for this format on a
  camera link (Rockchip's kernel calls it `UYVY8_2X8`, which mainline's `rkisp1` refuses)
- the pixel-rate control gives the rate that matches the link speed the chip is really set to.
  Mainline's `rkisp1` sets up its receiver from that number; Rockchip's driver reported a fixed
  600 MHz, which asks the receiver for a speed this processor does not have
- a test mode, `test_pattern=1` (or `2`), see below
- the EDID the chip offers no longer lists 3840x2160 (see "What a source is offered" below)
- when a capture starts, the driver raises the bus priority of the processor's camera block
  (RK3326 and PX30 only), see "Lost lines at 1920 wide" below

## Build

`./build-all.sh` builds the driver in its `wifi` step and puts it in the stick image. On its
own, after a kernel build (`STEPS=kernel ./build-all.sh`):

```sh
linux/hdmiin/build.sh        # gives out/kernel/hdmiin/rk628-hdmiin.ko
```

The kernel side is already in the tree and the configuration (`linux/kernel.fragment`,
`linux/dts/rk3326-hy300-txcz.dts`): the camera interface (`rkisp1`), its CSI D-PHY, and the
chip's node on I2C bus 2 at address 0x50.

## Using it on the projector

The driver does not load by itself. One command loads it and shows the picture full-screen,
from a terminal or from "HDMI input" in the menu:

```sh
hy300-hdmi           # wait for a picture on the HDMI socket and show it
hy300-hdmi status    # say what the chip sees
hy300-hdmi bars      # the chip's own colour bars, 1920x1080: a test of everything after its receiver
```

Esc, `q` or the remote's back button closes the picture. The camera block scales the picture
to the screen, so the player only handles a screen-sized picture. If the source changes
resolution, goes away or comes back, the viewer notices that frames have stopped and sets the
capture up again. The driver cannot be unloaded, so after `bars` the socket needs a restart, and
the other way round.

## Where it stands (December 2026, one TXCZ projector)

Works:

- the chip answers on I2C and identifies itself (`RK628F/H (20230321)`)
- the module loads and the driver starts; the chip's two CSI transmitters report their version
- the camera pipeline forms: `rk628 -> rkisp1_csi -> rkisp1_isp -> resizers -> /dev/video0, 1`
- the plug-detect line follows the cable (low while a source is plugged in), and the driver's
  hot-plug output toggles a line on the board
- **the whole path after the HDMI receiver**, tested with the chip's own colour bars (the test
  mode below): chip, 4-lane camera link, the processor's receiver and `rkisp1`, out of
  `/dev/video0`. With the projector's display running:
  - 1920x1080 at 60 frames a second: 1,204 frames with no data lost, and 20 saved frames all
    correct line for line
  - 1280x720 at 60: 604 frames, none lost
  - 1920x1080 at 30 and at 50, and 640x480 at 60: 300 frames each, none lost
- showing it on the projector: `hy300-hdmi bars` puts the 1920x1080 bars on the screen, scaled
  to 1024x576 by the camera block, and the player takes every frame (302 of 302 in 5 seconds)

- **a real HDMI picture.** With a laptop as the source the chip locks at once and
  `hy300-hdmi` shows the laptop's desktop on the projector, colours correct:
  - 1920x1080 at 60: 303 frames in 5 seconds, no data lost; the player missed 4 or 5 of them
  - 1920x1080 at 50 and at 30, and 1280x720 at 60: the player took every frame
  - when the laptop changes resolution the chip locks again by itself and the viewer restarts
    the capture at the new size (tried through all four modes in a row)
  - the chip reports the laptop's sound (48 kHz), but nothing is done with it yet
- a Mac as the source: 1920x1080 at 30 (the Mac's own choice), 121 frames in every 4 seconds,
  none missed, no data lost

Does not work yet:

- sound from HDMI: the chip's audio output is not wired into a sound card in the device tree
- interlaced sources (1080i) are untried

One thing that cost a day: the first source plugged in was not sending anything. The chip then
reports a cable (the plug-detect line follows it) but measures no clock at all, on every channel,
and the log fills with `hdmi rxphy lock failed`. That looks exactly like a broken receiver. It is
not: a source that is on locks at once. `hy300-hdmi status` shows which it is.

Checked while hunting that, and found in order: the EDID the chip offers reads back whole and
valid, the enable line Android holds high (`HDMI_EN`, GPIO3_A7) is high, the reset, interrupt and
plug-detect lines are the ones the stock device tree names, and the stock Android kernel's own
copy of this driver (read from its machine code) drives the hot-plug line the same way round and
starts the receiver with the same register values.

## What a source is offered

Rockchip's EDID for a single camera link listed 3840x2160 at 30 beside 1920x1080. A Linux laptop
chose 1920x1080 from it; a Mac chose the 4K mode, which one link into this processor cannot
carry, and the projector showed nothing. The table in `rk628_csi_v4l2.c` (`edid_init_data`) now
offers 1920x1080 at 50 in that slot and gives 150 MHz as its limit, and the same Mac sends
1920x1080. If a source sends something larger anyway, `hy300-hdmi` says so and waits.

## Testing the camera path without an HDMI source

Load the module with `test_pattern=1` and it stops looking at the HDMI socket. It acts as if a
source had locked and, when a capture starts, sends the chip's built-in colour bars
(`test_pattern=2` turns the bars the other way). `test_mode` picks the size: `0` 1280x720 at 60
(the default), `1` 1920x1080 at 60, `2` 640x480 at 60, `3` 1920x1080 at 30, `4` 1920x1080 at 50.
It can be changed while the module is loaded, as long as no capture is running:
`echo 1 > /sys/module/rk628_hdmiin/parameters/test_mode`.

```sh
insmod rk628-hdmiin.ko test_pattern=1
S="m00_b_rk628-csi 2-0050"
media-ctl -d /dev/media0 --set-v4l2 "'$S':0 [fmt:UYVY8_1X16/1280x720 field:none]"
media-ctl -d /dev/media0 --set-v4l2 "'rkisp1_csi':0 [fmt:UYVY8_1X16/1280x720 field:none]"
media-ctl -d /dev/media0 --set-v4l2 "'rkisp1_csi':1 [fmt:UYVY8_1X16/1280x720 field:none]"
media-ctl -d /dev/media0 --set-v4l2 "'rkisp1_isp':0 [fmt:UYVY8_1X16/1280x720 field:none crop:(0,0)/1280x720]"
media-ctl -d /dev/media0 --set-v4l2 "'rkisp1_isp':2 [fmt:YUYV8_2X8/1280x720 field:none crop:(0,0)/1280x720]"
media-ctl -d /dev/media0 --set-v4l2 "'rkisp1_resizer_mainpath':0 [fmt:YUYV8_2X8/1280x720 crop:(0,0)/1280x720]"
media-ctl -d /dev/media0 --set-v4l2 "'rkisp1_resizer_mainpath':1 [fmt:YUYV8_2X8/1280x720]"
v4l2-ctl -d /dev/video0 --set-fmt-video=width=1280,height=720,pixelformat=YUYV
v4l2-ctl -d /dev/video0 --stream-mmap=4 --stream-count=5 --stream-to=bars.yuv
```

The bars are not a broadcast test card: each one is the three channels set fully on or fully
off, put straight into Y, U and V, in bands 128 lines tall. They look odd as colours (the top
band comes out pink, not white). What matters is that every line of a band is identical and the
edges fall exactly on lines 128, 256 and so on.

`hy300-hdmi` runs the same set-up with the size the chip reports, with two changes: the last two
lines ask for `YUYV8_1_5X8` and `NV12` at the size of the screen, and `mpv` then plays
`av://v4l2:/dev/video0`. With mpv's default settings the player only kept up with half the
frames of a 1920x1080 picture at 60 a second; with `--profile=fast --fbo-format=rgba8
--dither=no` it takes them all.

`rkisp1` counts its own faults in `/sys/kernel/debug/ff4a0000.isp/` (`data_loss`,
`inform_size_error`, `mipi_error`). They should not move while a capture runs, apart from one or
two `mipi_error` at each start and stop.

## Lost lines at 1920 wide

The first 1920x1080 captures had a fault that 1280x720 did not: in about half the frames one
line went missing partway down, and everything below it moved up a line. `rkisp1`'s `data_loss`
counter climbed by 25 to 160 in 300 frames. It happened at 30, 50 and 60 frames a second alike,
and about once per frame of the projector's own display.

The cause is not the chip or the link. With the projector's display output switched off
(`xrandr --output LVDS-1 --off`) the same captures were perfect. The display controller and the
camera block share the memory bus, and the boot loader gives the display controller the highest
priority (3) and leaves the camera block at the lowest (0). At 1920 wide the camera block then
cannot always get its data out in time.

Setting priority 3 on the camera block's four bus channels (the registers at 0xff548008,
0xff548088, 0xff548108 and 0xff548188) cures it; priorities 1 and 2 do not, and neither does
raising the write channel alone or running the camera block's clock at 600 MHz in place of
400 MHz. The driver now sets them when a capture starts. Nobody has checked yet whether the
display pays for it with glitches of its own.

This is not special to HDMI input: any camera on mainline's `rkisp1` on an RK3326 or PX30, with
a display running, is likely to see the same.

Three traps found on the way:

- reading `/sys/kernel/debug/rk628/2-0050/registers/adapter` hangs the chip's I2C bus (both lines
  held low) until the chip is reset. Do not read that file on an RK628F.
- once the pipeline has formed, the module cannot be unloaded (`rmmod` says it is in use);
  restart to load a new build, or to switch the test mode on or off.
- `rkisp1` only offers the multi-plane capture interface. `v4l2-ctl` and `mpv` (FFmpeg 7.1)
  handle it; older tools that expect a plain webcam will say it is not a capture device.

## Trying a new kernel without writing it to the projector

A kernel or device tree can be started from RAM on a projector that has Linux installed, see
`kexecboot` in `linux/initramfs/`. That is how everything above was tried: the kernel in the
recovery partition was never touched.
