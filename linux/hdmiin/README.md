# HDMI input (work in progress)

The projector's HDMI socket is an input. On the TXCZ board it goes to a Rockchip **RK628F** chip,
which turns HDMI into a camera signal (4-lane MIPI CSI-2) that the processor's camera interface
receives. Android uses it to show another device's picture. Mainline Linux has no driver for the
chip, so this folder holds one.

**It does not show a picture yet.** What works and what doesn't is listed below.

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

## Build

After a kernel build (`STEPS=kernel ./build-all.sh`), against the same build tree:

```sh
docker run --rm --network none -v hy300-build-desk3-work:/build -v "$PWD/linux/hdmiin":/src hy300-build:arm64 bash -c \
  'make -C /build/linux-* ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O=/build/kbuild M=/src modules'
```

That gives `rk628-hdmiin.ko`. It is not yet built by `build-all.sh` or put in the stick image.

The kernel side is already in the tree and the configuration (`linux/desk3.fragment`,
`linux/dts/rk3326-hy300-unit3.dts`): the camera interface (`rkisp1`), its CSI D-PHY, and the
chip's node on I2C bus 2 at address 0x50.

## Where it stands (23 Dec 2026, one TXCZ projector)

Works:

- the chip answers on I2C and identifies itself (`RK628F/H (20230321)`)
- the module loads and the driver starts; the chip's two CSI transmitters report their version
- the camera pipeline forms: `rk628 -> rkisp1_csi -> rkisp1_isp -> resizers -> /dev/video0, 1`
- the plug-detect line follows the cable (low while a source is plugged in), and the driver's
  hot-plug output toggles a line on the board

Does not work yet:

- **no lock on the incoming signal.** With an HDMI source plugged in, the chip measures no clock
  at all (clock-measure register 0x3009c low half = 0, SCDC registers 0), with the hot-plug
  output in either polarity. Not yet known whether the source was sending anything at the time:
  the next test is a source that is known to be on (a laptop), or the same source on a monitor
  first.
- everything after the lock is untried: timings, the CSI output, a captured frame, a viewer
- sound from HDMI is not attempted

Two traps found on the way:

- reading `/sys/kernel/debug/rk628/2-0050/registers/adapter` hangs the chip's I2C bus (both lines
  held low) until the chip is reset. Do not read that file on an RK628F.
- once the pipeline has formed, the module cannot be unloaded (`rmmod` says it is in use);
  restart to load a new build.

## Trying a new kernel without writing it to the projector

A kernel or device tree can be started from RAM on a projector that has Linux installed, see
`kexecboot` in `linux/initramfs/`. That is how everything above was tried: the kernel in the
recovery partition was never touched.
