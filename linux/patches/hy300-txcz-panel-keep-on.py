#!/usr/bin/env python3
"""HY300 unit 3 (TXCZ board): never drop the LVDS panel's enable line once it is up.

    python3 -I hy300-txcz-panel-keep-on.py /path/to/linux-6.18.x       exit 0 = patched (or already)

27 Nov 13:05: Weston's first modeset made unit 3's picture dull again (lamp on, panel dark); a
second run of /bin/u3lcd (the panel controller's 26 command blocks) brought it back. panel-lvds
drops enable-gpios (GPIO3_C7) in unprepare at every modeset; on unit 3 that line powers the panel
controller, whose settings are sent once after boot, as unit 3's own Android kernel does (it never
lowers the line again either). So for compatible "hy300,txcz-lvds-1024x600" only, unprepare leaves
the line high. Every other panel is untouched. Every edit must find its anchor exactly once.
"""
import os
import sys

TAG = "HY300 unit 3 (TXCZ): keep the panel controller powered"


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
    new = """	/* %s: its enable line powers the panel
	 * controller, whose settings (/bin/u3lcd) are sent once after boot; dropping the line at a
	 * modeset wipes them (27 Nov). Its vendor kernel never lowers it either. */
	if (lvds->enable_gpio && !of_device_is_compatible(lvds->dev->of_node, "hy300,txcz-lvds-1024x600"))
		gpiod_set_value_cansleep(lvds->enable_gpio, 0);
""" % TAG
    src = src.replace(old, new)
    open(p, "w").write(src)
    print("hy300-txcz-panel-keep-on: patched panel_lvds_unprepare")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
