#!/usr/bin/env python3
"""Gets a picture out of the RK3326S: its LVDS transmitter has to be started in its own way (run by linux/build.sh).

    python3 -I hy300-px30s-dsidphy.py /path/to/linux-6.18.x       exit 0 = patched (or already)

The TXCZ board has an RK3326S, which Rockchip also calls PX30S. Mainline Linux drives its display transmitter (the
D-PHY) like the one in the older RK3326. Then everything looks right (CRTC active, LVDS-1 enabled, GRF PD_VO_CON1
reads 0x1840) and the lamp is lit, but the panel shows nothing.

Rockchip's U-Boot (next-dev, drivers/video/drm/inno_video_combo_phy.c) treats the S chip (soc_is_px30s()) differently:
  - it uses the description of the 2.5 GHz D-PHY, not the 1 GHz one;
  - in LVDS mode it sets a voltage register (inno_dsiphy_lvds_voltage_set()): LVDS part, register 0x04, bits 5:4 = VCOM,
    2 for 950 mV, and bits 7:6 = VOD, 2 for 350 mV, so 0xA0 in bits 7:4. (Those are its defaults for "inno,lvds-vcom"
    and "inno,lvds-vod".) The RK3326 has no such register, and mainline was written for that one, so it never sets it.
The order matters too. Rockchip's U-Boot and its 4.19 kernel reset the LVDS logic first, before they choose the mode
and start the PLL. Mainline resets it last, and that puts the voltage register back to its default (it then reads
0x0A). Setting the register afterwards, with LVDS already running, does not bring a picture. So on the S chip this
patch resets first, sets the voltage, and leaves the late reset out. Android runs with the same voltage.

All of this is only for the compatible "rockchip,px30s-dsi-dphy", which linux/dts/rk3326-hy300-txcz.dts uses. It gets
the 2.5 GHz data that mainline has for the RK3568 and RV1126, and the start described above. Every other chip is
driven as before. Every edit must find its place in the source exactly once, or the build stops.
"""
import os
import sys

DATA = '''/* RK3326S (PX30S): 2.5 GHz D-PHY with an LVDS voltage register */
static const struct inno_video_phy_plat_data px30s_video_phy_plat_data = {
	.inno_mipi_dphy_timing_table = inno_mipi_dphy_timing_table_max_2_5GHz,
	.num_timings = ARRAY_SIZE(inno_mipi_dphy_timing_table_max_2_5GHz),
	.max_rate = MAX_2_5GHZ,
};

'''

LVDS_SET = '''	/* RK3326S (HY300, TXCZ board): Rockchip's order and voltage. Reset the LVDS logic first, then set
	 * VCOM to 950 mV and VOD to 350 mV, as Rockchip's U-Boot does (Android keeps that value). */
	if (of_device_is_compatible(inno->dev->of_node, "rockchip,px30s-dsi-dphy")) {
		phy_update_bits(inno, REGISTER_PART_LVDS, 0x00,
				LVDS_DIGITAL_INTERNAL_RESET_MASK,
				LVDS_DIGITAL_INTERNAL_RESET_ENABLE);
		udelay(1);
		phy_update_bits(inno, REGISTER_PART_LVDS, 0x00,
				LVDS_DIGITAL_INTERNAL_RESET_MASK,
				LVDS_DIGITAL_INTERNAL_RESET_DISABLE);
		phy_update_bits(inno, REGISTER_PART_LVDS, 0x04, 0xf0, 0xa0);
	}
	/* Select LVDS mode */
	phy_update_bits(inno, REGISTER_PART_LVDS, 0x03,
			MODE_ENABLE_MASK, LVDS_MODE_ENABLE);
'''

MATCH = '''	}, {
		.compatible = "rockchip,px30s-dsi-dphy",
		.data = &max_2_5ghz_video_phy_plat_data,
'''


def once(src, a):
    n = src.count(a)
    if n != 1:
        sys.exit("hy300-px30s-dsidphy: anchor found %d times: %r" % (n, a[:60]))


LATE_RESET = '''	/* Reset LVDS digital logic */
	phy_update_bits(inno, REGISTER_PART_LVDS, 0x00,
			LVDS_DIGITAL_INTERNAL_RESET_MASK,
			LVDS_DIGITAL_INTERNAL_RESET_ENABLE);
	udelay(1);
	phy_update_bits(inno, REGISTER_PART_LVDS, 0x00,
			LVDS_DIGITAL_INTERNAL_RESET_MASK,
			LVDS_DIGITAL_INTERNAL_RESET_DISABLE);
	/* Enable LVDS digital logic */
'''

LATE_RESET_NEW = '''	/* Reset LVDS digital logic (not on the RK3326S: Rockchip resets it first, above) */
	if (!of_device_is_compatible(inno->dev->of_node, "rockchip,px30s-dsi-dphy")) {
		phy_update_bits(inno, REGISTER_PART_LVDS, 0x00,
				LVDS_DIGITAL_INTERNAL_RESET_MASK,
				LVDS_DIGITAL_INTERNAL_RESET_ENABLE);
		udelay(1);
		phy_update_bits(inno, REGISTER_PART_LVDS, 0x00,
				LVDS_DIGITAL_INTERNAL_RESET_MASK,
				LVDS_DIGITAL_INTERNAL_RESET_DISABLE);
	}
	/* Enable LVDS digital logic */
'''


def main(tree):
    path = os.path.join(tree, "drivers/phy/rockchip/phy-rockchip-inno-dsidphy.c")
    src = open(path).read()
    if "rockchip,px30s-dsi-dphy" in src:
        print("hy300-px30s-dsidphy: already applied")
        return
    a1 = "static const struct inno_video_phy_plat_data max_1ghz_video_phy_plat_data = {"
    a2 = '''	/* Select LVDS mode */
	phy_update_bits(inno, REGISTER_PART_LVDS, 0x03,
			MODE_ENABLE_MASK, LVDS_MODE_ENABLE);
'''
    a3 = '''		.compatible = "rockchip,px30-dsi-dphy",
		.data = &max_1ghz_video_phy_plat_data,
'''
    for a in (a1, a2, a3):
        once(src, a)
    once(src, LATE_RESET)
    src = src.replace(LATE_RESET, LATE_RESET_NEW, 1)
    src = src.replace(a2, LVDS_SET, 1)
    src = src.replace(a3, a3 + MATCH, 1)
    open(path, "w").write(src)
    print("hy300-px30s-dsidphy: applied")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
