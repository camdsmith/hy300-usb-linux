#!/usr/bin/env python3
"""RK3326S / PX30S LVDS output for a Linux 6.18 tree: the D-PHY's LVDS voltage register.

    python3 -I hy300-px30s-dsidphy.py /path/to/linux-6.18.x       exit 0 = patched (or already)

27 Nov 10:20: ACTIVE. Setting the register at run time (devmem, LVDS already running) did not
bring an image; Android runs with U-Boot's value in it and the LVDS link started in U-Boot's
order, so the patch now reproduces both at link start: Rockchip's 4.19 kernel and U-Boot reset
the LVDS digital logic FIRST (before mode select and PLL), mainline resets it last.
10:35: the first version also kept mainline's late reset, which put the voltage register back
to its default (read 0x0A after boot), so the S chip still started in mainline's order. Now the
late reset is skipped for rockchip,px30s-dsi-dphy: reset first and only first, as Rockchip does.

Why: unit 3 is an RK3326S. Rockchip's U-Boot (next-dev, drivers/video/drm/inno_video_combo_phy.c)
gives the S chip the 2.5 GHz D-PHY description (soc_is_px30s()) and, in LVDS mode, calls
inno_dsiphy_lvds_voltage_set(): LVDS part reg 0x04, bits 5:4 = VCOM, bits 7:6 = VOD, defaults
"inno,lvds-vcom" 950 mV -> VCOM(2) and "inno,lvds-vod" 350 mV -> VOD(2), i.e. 0xA0 in bits 7:4.
Its comment: the 1 GHz version (RK3326) "does not have voltage register", which is why mainline,
written for the RK3326, never sets it. On unit 3 the panel is lit but shows nothing while the
whole display pipeline is up (CRTC active, LVDS-1 enabled, GRF PD_VO_CON1 0x1840 = unit 1's).

Adds compatible "rockchip,px30s-dsi-dphy" (mainline's own 2.5 GHz data, as used for the RK3568 and
RV1126, + the S-chip LVDS start below); every other
compatible is untouched. Every edit must find its anchor exactly once, or the build stops.
"""
import os
import sys

DATA = '''/* RK3326S (PX30S): 2.5 GHz D-PHY with an LVDS voltage register (HY300 unit 3) */
static const struct inno_video_phy_plat_data px30s_video_phy_plat_data = {
	.inno_mipi_dphy_timing_table = inno_mipi_dphy_timing_table_max_2_5GHz,
	.num_timings = ARRAY_SIZE(inno_mipi_dphy_timing_table_max_2_5GHz),
	.max_rate = MAX_2_5GHZ,
};

'''

LVDS_SET = '''	/* RK3326S (HY300 unit 3): Rockchip's order and voltage. Reset the LVDS digital logic first,
	 * then VCOM 950 mV / VOD 350 mV as Rockchip's U-Boot sets them (Android keeps that value). */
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
