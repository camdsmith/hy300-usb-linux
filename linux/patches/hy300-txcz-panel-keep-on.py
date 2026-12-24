#!/usr/bin/env python3
"""Keeps the LCD panel's controller powered while the desktop changes the screen mode (run by linux/build.sh).

    python3 -I hy300-txcz-panel-keep-on.py /path/to/linux-6.18.x       exit 0 = patched (or already)

The panel on the TXCZ board has a controller of its own, and /bin/txcz-panel sends it its settings once, at the start.
The kernel's panel driver (panel-lvds) takes the panel's enable line (GPIO3_C7) low at every change of mode, and the
desktop makes such a change when it comes up. On this board that line powers the controller, so the settings would be
lost: the lamp stays lit, but the picture is gone until txcz-panel runs again.

Android's kernel sends the settings only once too, and never takes the line low. So for this one panel (compatible
"hy300,txcz-lvds-1024x600") the driver now leaves it high. Every other panel is handled as before.

The edit must find its place in the source exactly once, or the build stops.
"""
import os
import sys

TAG = "HY300 (TXCZ board): keep the panel controller powered"


def main(root):
    p = os.path.join(root, "drivers/gpu/drm/panel/panel-lvds.c")
    src = open(p).read()
    if TAG in src:
        print("hy300-txcz-panel-keep-on: already applied")
        return 0
    old = """	if (lvds->enable_gpio)
		gpiod_set_value_cansleep(lvds->enable_gpio, 0);
"""
    n = src.count(old)
    if n != 1:
        sys.exit("hy300-txcz-panel-keep-on: anchor found %d times" % n)
    new = """	/* %s. This line is its supply, and
	 * its settings are sent only once, at the start (/bin/txcz-panel). If the line went low at a change
	 * of mode, they would be gone. Android's kernel never takes it low either. */
	if (lvds->enable_gpio && !of_device_is_compatible(lvds->dev->of_node, "hy300,txcz-lvds-1024x600"))
		gpiod_set_value_cansleep(lvds->enable_gpio, 0);
""" % TAG
    src = src.replace(old, new)
    open(p, "w").write(src)
    print("hy300-txcz-panel-keep-on: patched panel_lvds_unprepare")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
