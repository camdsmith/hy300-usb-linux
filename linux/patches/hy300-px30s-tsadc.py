#!/usr/bin/env python3
"""Teaches the kernel to read the temperature sensor of the RK3326S (run by linux/build.sh).

    python3 -I hy300-px30s-tsadc.py /path/to/linux-6.18.x        exit 0 = patched (or already)
    python3 -I hy300-px30s-tsadc.py selftest                     check the numbers that go into the table

The TXCZ board has an RK3326S, which Rockchip also calls PX30S. (The projector's own U-Boot takes it for one: it
switches cpu0 from cpu0-opp-table to px30s-cpu0-opp-table.) Mainline Linux reads the sensor of every px30 the way the
RK3326 needs it: channel inverted in GRF_SOC_CON2, the "v3" control (Q_SEL), and the RK3328's table, which has codes
of about 296 to 688 for -40 to 125 C. The S chip gives 12-bit codes of about 2800 to 3200. Mainline takes those for
hotter than anything in its table, so the shutdown at 120 C fires at once, and the projector goes dark and stays dark.

So this adds what Rockchip's own kernel does for the S chip (rockchip-linux/kernel develop-4.19 and develop-5.10,
drivers/thermal/rockchip_thermal.c, px30s_tsadc_data, used if soc_is_px30s()):
  initialize = rk_tsadcv10_initialize = rk_tsadcv2_initialize, then
               GRF_SOC_CON0 (0x0400) <- (0x10001 << 4)   TDC mode
               GRF_SOC_CON0 (0x0400) <- (0xf0007 << 0)   trim
  control    = rk_tsadcv2_control (no Q_SEL)
  irq_ack    = rk_tsadcv3_irq_ack; get_temp / alarm / tshut temp / tshut mode = the v2 ones
  conversion = a straight line: code = DIV_ROUND_UP(temp/100 * k, 10000) + b, k = 2699, b = 2796
               (temp in millidegrees), data mask 0xfff, ADC_INCREMENT.
Mainline can only look things up in a table, so the line is written out as one, with an entry every 5 C from -40 to
125 C. Between two entries mainline works out the value itself. One code is about 0.37 C.

All of this is only for the compatible "rockchip,px30s-tsadc", which linux/dts/rk3326-hy300-txcz.dts uses. Every other
px30 is read as before. Every edit must find its place in the source exactly once, or the build stops.
"""
import math
import os
import sys

K, B = 2699, 2796


def c_div(n, d):
    """C integer division (truncates toward zero)."""
    q = abs(n) // abs(d)
    return q if (n >= 0) == (d > 0) else -q


def code_of(temp_c):
    # Rockchip's rk_tsadcv2_temp_to_code for kNum, in C int arithmetic:
    # DIV_ROUND_UP(temp / 100 * kNum, 10000) + bNum, DIV_ROUND_UP(n, d) = (n + d - 1) / d
    n = c_div(temp_c * 1000, 100) * K
    return c_div(n + 10000 - 1, 10000) + B


def table_c():
    rows = ["\t{0, -40000},"]
    for t in range(-40, 126, 5):
        rows.append("\t{%d, %d}," % (code_of(t), t * 1000))
    rows.append("\t{TSADCV2_DATA_MASK, 125000},")
    return "static const struct tsadc_table px30s_code_table[] = {\n" + "\n".join(rows) + "\n};\n\n"


FUNCS = r'''#define HY300_PX30_GRF_SOC_CON0		0x0400
#define HY300_PX30S_TSADC_TDC_MODE	(0x10001 << 4)
#define HY300_PX30S_TSADC_TRIM		(0xf0007 << 0)

/* RK3326S (PX30S): Rockchip's rk_tsadcv10_initialize */
static void rk_tsadc_px30s_initialize(struct regmap *grf, void __iomem *regs,
				      enum tshut_polarity tshut_polarity)
{
	rk_tsadcv2_initialize(grf, regs, tshut_polarity);
	regmap_write(grf, HY300_PX30_GRF_SOC_CON0, HY300_PX30S_TSADC_TDC_MODE);
	regmap_write(grf, HY300_PX30_GRF_SOC_CON0, HY300_PX30S_TSADC_TRIM);
}

static const struct rockchip_tsadc_chip px30s_tsadc_data = {
	/* cpu, gpu */
	.chn_offset = 0,
	.chn_num = 2,
	.grf_required = true,
	.tshut_mode = TSHUT_MODE_CRU,
	.tshut_temp = 95000,
	.initialize = rk_tsadc_px30s_initialize,
	.irq_ack = rk_tsadcv3_irq_ack,
	.control = rk_tsadcv2_control,
	.get_temp = rk_tsadcv2_get_temp,
	.set_alarm_temp = rk_tsadcv2_alarm_temp,
	.set_tshut_temp = rk_tsadcv2_tshut_temp,
	.set_tshut_mode = rk_tsadcv2_tshut_mode,
	.table = {
		.id = px30s_code_table,
		.length = ARRAY_SIZE(px30s_code_table),
		.data_mask = TSADCV2_DATA_MASK,
		.mode = ADC_INCREMENT,
	},
};

'''

MATCH = '''	{	.compatible = "rockchip,px30s-tsadc",
		.data = (void *)&px30s_tsadc_data,
	},
'''


def once(src, anchor):
    n = src.count(anchor)
    if n != 1:
        sys.exit("hy300-px30s-tsadc: anchor found %d times: %r" % (n, anchor[:60]))


def main(tree):
    path = os.path.join(tree, "drivers/thermal/rockchip_thermal.c")
    src = open(path).read()
    if "px30s_tsadc_data" in src:
        print("hy300-px30s-tsadc: already applied")
        return
    a1 = "static const struct tsadc_table rk3328_code_table[] = {"
    a2 = "static const struct rockchip_tsadc_chip px30_tsadc_data = {"
    a3 = '''	{	.compatible = "rockchip,px30-tsadc",'''
    for a in (a1, a2, a3):
        once(src, a)
    # the table first (it must precede its use), then the init function and chip data right
    # before px30's (after every rk_tsadcv2_* / v3 helper they call), then the match entry
    src = src.replace(a1, table_c() + a1, 1)
    src = src.replace(a2, FUNCS + a2, 1)
    src = src.replace(a3, MATCH + a3, 1)
    open(path, "w").write(src)
    print("hy300-px30s-tsadc: applied (table %d entries, 25 C = code %d, 120 C = code %d)"
          % (35, code_of(25), code_of(120)))


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "selftest":
        # Rockchip's formula: 25 C -> 2864, 120 C -> 3120; the table rises monotonically.
        codes = [code_of(t) for t in range(-40, 126, 5)]
        ok = code_of(25) == 2864 and code_of(120) == 3120 and codes == sorted(codes) and len(set(codes)) == len(codes)
        print("selftest: %s (25 C %d, 120 C %d, -40 C %d, 125 C %d)" % ("PASS" if ok else "FAIL", code_of(25), code_of(120), code_of(-40), code_of(125)))
        sys.exit(0 if ok else 1)
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
