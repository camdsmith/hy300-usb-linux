#!/usr/bin/env python3
"""Check a compiled HY300 (Q2707 board) device tree before it can reach the projector.

    python3 -I check_dtb.py DTB [ALLOWLIST] [--print-enabled]

Fails (exit 1) unless every assertion below holds:
  - the exact set of enabled nodes with a `compatible` equals ALLOWLIST
    (one node path per line), so any node that starts binding a driver is caught;
  - no CPU has an OPP table or idle states;
  - the clock controllers have no assigned-clocks;
  - uart2 has no pinctrl; no PMIC (rk8xx) node, no I2C, no eMMC, no SD, no VOP,
    no GPU, no tsadc is enabled;
  - the OTG controller is a role-switched USB device;
  - 0x08300000 + 128 KiB is reserved no-map;
  - chosen/bootargs carries the tokens the kernel relies on.

Parses the flattened tree itself rather than trusting a tool's text output.
"""
import struct
import sys

FDT_BEGIN_NODE, FDT_END_NODE, FDT_PROP, FDT_NOP, FDT_END = 1, 2, 3, 4, 9


def parse(blob):
    magic, totalsize, off_struct, off_strings = struct.unpack_from(">IIII", blob, 0)
    if magic != 0xD00DFEED:
        raise SystemExit("not a DTB")
    nodes = {}
    path = []
    i = off_struct
    while True:
        tok = struct.unpack_from(">I", blob, i)[0]
        i += 4
        if tok == FDT_BEGIN_NODE:
            end = blob.index(b"\0", i)
            name = blob[i:end].decode()
            i = (end + 4) & ~3
            path.append(name)
            p = "/" + "/".join(x for x in path if x)
            nodes[p] = {}
        elif tok == FDT_END_NODE:
            path.pop()
        elif tok == FDT_PROP:
            ln, nameoff = struct.unpack_from(">II", blob, i)
            i += 8
            val = blob[i:i + ln]
            i = (i + ln + 3) & ~3
            name = blob[off_strings + nameoff:blob.index(b"\0", off_strings + nameoff)].decode()
            p = "/" + "/".join(x for x in path if x)
            nodes[p][name] = val
        elif tok == FDT_NOP:
            continue
        elif tok == FDT_END:
            break
        else:
            raise SystemExit("bad token %d" % tok)
    return nodes


def s(v):
    return v.rstrip(b"\0").decode("latin-1") if v is not None else None


def enabled(nodes, p):
    parts = p.split("/")
    for k in range(1, len(parts) + 1):
        q = "/".join(parts[:k]) or "/"
        st = s(nodes.get(q, {}).get("status"))
        if st is not None and st not in ("okay", "ok"):
            return False
    return True


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    nodes = parse(open(args[0], "rb").read())
    en = sorted(p for p, props in nodes.items() if "compatible" in props and enabled(nodes, p))
    if "--print-enabled" in sys.argv:
        print("\n".join(en))
        return 0
    bad = []

    def need(cond, msg):
        if not cond:
            bad.append(msg)

    if len(args) > 1:
        allow = sorted(l.strip() for l in open(args[1]) if l.strip() and not l.startswith("#"))
        extra = sorted(set(en) - set(allow))
        missing = sorted(set(allow) - set(en))
        need(not extra, "enabled but not on the allowlist: %s" % extra)
        need(not missing, "on the allowlist but not enabled: %s" % missing)
    else:
        bad.append("no allowlist given")
    if "--allowlist-only" in sys.argv:
        # the TXCZ board and others: every check below is a Q2707 fact (pins, timings, reservations)
        for m in bad:
            print("FAIL", m)
        print("allowlist check: %s (%d enabled nodes)" % ("FAILED" if bad else "OK", len(en)))
        return 1 if bad else 0

    def find(prefix):
        return [p for p in nodes if p.split("/")[-1].startswith(prefix)]

    for c in [p for p in nodes if p.startswith("/cpus/cpu@")]:
        need("operating-points-v2" not in nodes[c], c + " still has an OPP table")
        need("cpu-idle-states" not in nodes[c], c + " still has idle states")
    v12 = "--stage=v12" in sys.argv
    v11 = "--stage=v11" in sys.argv or v12
    v10 = "--stage=v10" in sys.argv or v11
    v9 = "--stage=v9" in sys.argv or v10
    v8 = "--stage=v8" in sys.argv or v9
    v7 = "--stage=v7" in sys.argv or v8
    v6 = "--stage=v6" in sys.argv or v7
    v5 = "--stage=v5" in sys.argv or v6
    v4 = "--stage=v4" in sys.argv or v5
    # No enabled node may change a clock at probe. One exception, v4 only: the
    # temperature sensor sets its own conversion clock (SCLK_TSADC, 50 kHz: a divider of its
    # own, no PLL or bus clock), checked further down.
    for p, props in nodes.items():
        if enabled(nodes, p):
            for prop in ("assigned-clocks", "assigned-clock-rates", "assigned-clock-parents"):
                if v4 and p.split("/")[-1] == "tsadc@ff280000" and prop != "assigned-clock-parents":
                    continue
                need(prop not in props, "%s has %s" % (p, prop))
    for p in find("serial@ff160000"):
        need("pinctrl-0" not in nodes[p], p + " still has pinctrl-0")
        if "--no-uart" in sys.argv:
            # NOUART=1 (make-linux-loader.sh): the serial console must not come up
            need(not enabled(nodes, p), p + " (uart2) is enabled, but --no-uart was given")
        else:
            need(enabled(nodes, p), p + " (uart2) is not enabled")
    for p, props in nodes.items():
        comp = s(props.get("compatible")) or ""
        if any(k in comp for k in ("rk808", "rk809", "rk817", "rk818")):
            need(not enabled(nodes, p), p + " is a PMIC and enabled")
    hogs = sorted(p for p, props in nodes.items() if "gpio-hog" in props)
    if v5:
        # v5 = v4 + the fan: one hog, on gpio0 (ff040000) pin 17 (C1), active low, driven to
        # its active level. The pin and polarity are the vendor tree's own fan-gpios.
        # --sdclk-test (v5c): one more hog, the SD clock pin GPIO1_D6 (pin 30) held high.
        want_hogs = ["/pinctrl/gpio@ff040000/fan-hog"]
        if "--sdclk-test" in sys.argv:
            ck = "/pinctrl/gpio@ff250000/sdclk-test-hog"
            want_hogs.append(ck)
            need(ck in nodes and nodes[ck].get("gpios") == struct.pack(">II", 30, 0) and "output-high" in nodes[ck]
                 and "output-low" not in nodes[ck], ck + " must be pin 30 (GPIO1_D6), active high, output-high")
        need(hogs == sorted(want_hogs), "hogs must be exactly %s, found %s" % (sorted(want_hogs), hogs))
        for p in [h for h in hogs if h.endswith("/fan-hog")]:
            need(nodes[p].get("gpios") == struct.pack(">II", 17, 1), p + " must be pin 17 (GPIO0_C1), active low")
            # Default: asserted (output-high with the active-low flag = pin low). --fan-pin-high
            # (v5h): deasserted (output-low = pin physically high). Never an input, never both.
            want, other = ("output-low", "output-high") if "--fan-pin-high" in sys.argv else ("output-high", "output-low")
            need(want in nodes[p] and other not in nodes[p] and "input" not in nodes[p], "%s must be %s" % (p, want))
    else:
        need(not hogs, "GPIO hogs present before v5: %s" % hogs)
    if v6:
        # v6 = v5 + the microSD slot, in its slowest and simplest form: 3.3 V signalling only,
        # no UHS, no supplies, polled detect, SD memory cards only, 25 MHz at most.
        sdn = find("mmc@ff370000")
        need(len(sdn) == 1, "sdmmc not found")
        for p in sdn:
            need(enabled(nodes, p), p + " (sdmmc) must be enabled in v6")
            for prop in ("vmmc-supply", "vqmmc-supply", "sd-uhs-sdr12", "sd-uhs-sdr25", "sd-uhs-sdr50", "sd-uhs-sdr104",
                         "sd-uhs-ddr50", "cap-mmc-highspeed", "mmc-hs200-1_8v", "non-removable"):
                need(prop not in nodes[p], "%s has %s" % (p, prop))
            for prop in ("no-1-8-v", "broken-cd", "no-mmc", "no-sdio"):
                need(prop in nodes[p], "%s lacks %s" % (p, prop))
            mf = nodes[p].get("max-frequency")
            # v12: SD high speed (50 MHz, still 3.3 V, no UHS); before v12: 25 MHz
            lim = 50000000 if v12 else 25000000
            need(mf is not None and struct.unpack(">I", mf)[0] <= lim, p + " max-frequency must be <= %d MHz" % (lim // 1000000))
            bw = nodes[p].get("bus-width")
            need(bw is not None and struct.unpack(">I", bw)[0] in (1, 4), p + " bus-width must be 1 or 4")
    if v7:
        # v7 = v6 + the display: VOPB -> LVDS (D-PHY) -> panel-lvds with the Q2707 panel's own timings;
        # the lamp is a gpio-backlight on GPIO0_A4 that the panel does not reference and that
        # has no default-on, so nothing lights it at boot.
        ph = {}
        for p, props in nodes.items():
            if "phandle" in props:
                ph[struct.unpack(">I", props["phandle"])[0]] = p
        def gpio(prop):
            if prop is None or len(prop) != 12:
                return None
            h, pin, flag = struct.unpack(">III", prop)
            return ph.get(h, "?").split("/")[-1], pin, flag
        for p in ("/display-subsystem", "/vop@ff460000", "/iommu@ff460f00", "/syscon@ff140000/lvds", "/phy@ff2e0000"):
            need(p in nodes and enabled(nodes, p), p + " must be enabled in v7")
        for p in ("/vop@ff470000", "/iommu@ff470f00", "/dsi@ff450000"):
            need(p not in nodes or not enabled(nodes, p), p + " must stay disabled in v7")
        panels = [p for p, props in nodes.items() if "panel-lvds" in (s(props.get("compatible")) or "") or b"panel-lvds" in props.get("compatible", b"")]
        need(len(panels) == 1, "v7 needs exactly one panel-lvds node, found %s" % panels)
        for p in panels:
            pr = nodes[p]
            need(s(pr.get("data-mapping")) == "vesa-24", p + " data-mapping must be vesa-24")
            need("backlight" not in pr, p + " must not reference the lamp (it would light at modeset)")
            need(gpio(pr.get("enable-gpios")) == ("gpio@ff040000", 5, 1), p + " enable must be GPIO0_A5 active low")
            # the reset is the helper's (/bin/hy300panel): panel-lvds would hold it asserted
            need("reset-gpios" not in pr, p + " must not have reset-gpios (panel-lvds never releases it)")
            t = nodes.get(p + "/panel-timing", {})
            want = {"clock-frequency": 62000000, "hactive": 1280, "vactive": 720, "hfront-porch": 40,
                    "hback-porch": 80, "hsync-len": 80, "vfront-porch": 20, "vback-porch": 20, "vsync-len": 8}
            for k, v in want.items():
                need(t.get(k) == struct.pack(">I", v), "%s/panel-timing %s must be %d" % (p, k, v))
        lamps = [p for p, props in nodes.items() if b"gpio-backlight" in props.get("compatible", b"")]
        need(len(lamps) == 1, "v7 needs exactly one gpio-backlight (the lamp), found %s" % lamps)
        for p in lamps:
            need(gpio(nodes[p].get("gpios")) == ("gpio@ff040000", 4, 0), p + " must be GPIO0_A4 active high")
            need("default-on" not in nodes[p], p + " must not have default-on (lamp off at boot)")
    if v8:
        # v8 = v7 + the GPU at the clock it boots with: no OPP table (no devfreq), no supply,
        # nothing that sets a clock. The generic assigned-clocks rule above covers the last.
        g = "/gpu@ff400000"
        need(g in nodes and enabled(nodes, g), g + " must be enabled in v8")
        for prop in ("operating-points-v2", "mali-supply"):
            need(prop not in nodes.get(g, {}), "%s must not have %s (no voltage control here)" % (g, prop))
    if v10:
        # v10 = v9 + the Wi-Fi module's SDIO bus: 3.3 V only, no UHS, at most 50 MHz; its power is
        # one gpio switch (GPIO0_A1, a fixed regulator that sets no voltage) and WL_REG_ON
        # (GPIO0_A2 through mmc-pwrseq-simple). The only regulator in the whole tree is that one.
        ph = {}
        for p, props in nodes.items():
            if "phandle" in props:
                ph[struct.unpack(">I", props["phandle"])[0]] = p
        def gp(prop):
            if prop is None or len(prop) != 12:
                return None
            h, pin, flag = struct.unpack(">III", prop)
            return ph.get(h, "?").split("/")[-1], pin, flag
        sd = "/mmc@ff380000"
        need(sd in nodes and enabled(nodes, sd), sd + " (sdio) must be enabled in v10")
        pr = nodes.get(sd, {})
        for prop in ("vqmmc-supply", "sd-uhs-sdr12", "sd-uhs-sdr25", "sd-uhs-sdr50", "sd-uhs-sdr104", "sd-uhs-ddr50", "mmc-hs200-1_8v"):
            need(prop not in pr, "%s has %s" % (sd, prop))
        for prop in ("no-1-8-v", "non-removable", "no-sd", "no-mmc", "mmc-pwrseq", "vmmc-supply"):
            need(prop in pr, "%s lacks %s" % (sd, prop))
        mf = pr.get("max-frequency")
        need(mf is not None and struct.unpack(">I", mf)[0] <= 50000000, sd + " max-frequency must be <= 50 MHz")
        regs = [p for p, props in nodes.items() if b"regulator-fixed" in props.get("compatible", b"") or b"regulator-gpio" in props.get("compatible", b"")]
        need(regs == ["/vcc-wifi"], "the only regulator must be /vcc-wifi, found %s" % regs)
        for p in regs:
            need(gp(nodes[p].get("gpio")) == ("gpio@ff040000", 1, 0), p + " must switch GPIO0_A1 active high")
            for prop in ("regulator-always-on", "regulator-boot-on"):
                need(prop not in nodes[p], "%s must not have %s" % (p, prop))
            # min = max = 3.3 V only: a label for the SDIO core's OCR window (a fixed switch sets
            # no voltage); anything else would be a claim about a rail we do not control
            for prop in ("regulator-min-microvolt", "regulator-max-microvolt"):
                need(nodes[p].get(prop) == struct.pack(">I", 3300000), "%s %s must be exactly 3300000" % (p, prop))
        ps = "/sdio-pwrseq"
        need(gp(nodes.get(ps, {}).get("reset-gpios")) == ("gpio@ff040000", 2, 1), ps + " reset must be GPIO0_A2 active low")
    if v11:
        # v11: the SD slot on four data lines (v6's speed and voltage rules still apply)
        for p in find("mmc@ff370000"):
            bw = nodes[p].get("bus-width")
            need(bw is not None and struct.unpack(">I", bw)[0] == 4, p + " must be 4-bit in v11")
            need(len(nodes[p].get("pinctrl-0", b"")) == 12, p + " pinctrl-0 must name clk, cmd and the 4-bit bus")
    v3 = "--stage=v3" in sys.argv
    v2 = "--stage=v2" in sys.argv or v3 or v4
    if v4:
        # v4 = v2 + the SoC temperature sensor: over-temperature resets through the CRU
        # (mode 0), never through the OTP pin, and the node muxes no pin (GPIO0_A6 is not
        # known to be free on this board).
        ts = find("tsadc@ff280000")
        need(len(ts) == 1, "tsadc not found")
        for p in ts:
            need(enabled(nodes, p), p + " (tsadc) must be enabled in v4")
            for prop in ("pinctrl-names", "pinctrl-0", "pinctrl-1", "pinctrl-2"):
                need(prop not in nodes[p], "%s has %s" % (p, prop))
            need(nodes[p].get("rockchip,hw-tshut-mode") == struct.pack(">I", 0), p + " hw-tshut-mode must be 0 (CRU reset)")
            need(nodes[p].get("assigned-clock-rates") == struct.pack(">I", 50000), p + " may only set its own clock to 50 kHz")
            need(len(nodes[p].get("assigned-clocks", b"")) == 8, p + " assigned-clocks must name one clock")
    if v3:
        # v3: the PMIC's bus (i2c0, ff180000) is on, with no enabled child node, so no
        # driver can bind to the PMIC; every other i2c bus stays off.
        for p in find("i2c@ff180000"):
            need(enabled(nodes, p), p + " (the PMIC bus) must be enabled in v3")
            kids = [q for q in nodes if q.startswith(p + "/") and "compatible" in nodes[q] and enabled(nodes, q)]
            need(not kids, "%s has enabled children %s: a driver could bind to the PMIC" % (p, kids))
    if v2:
        # v2: the eMMC is on, but only in plain high-speed mode with no supplies.
        for p in find("mmc@ff390000"):
            need(enabled(nodes, p), p + " (eMMC) must be enabled in v2")
            for prop in ("mmc-hs200-1_8v", "mmc-hs400-1_8v", "mmc-hs400-enhanced-strobe", "vmmc-supply", "vqmmc-supply", "mmc-ddr-1_8v"):
                need(prop not in nodes[p], "%s has %s" % (p, prop))
            mf = nodes[p].get("max-frequency")
            need(mf is not None and struct.unpack(">I", mf)[0] <= 52000000, p + " max-frequency must be <= 52 MHz")
            need("non-removable" in nodes[p], p + " must be non-removable")
    for prefix in ("i2c@", "mmc@ff370000", "vop@", "gpu@", "tsadc@", "dsi@", "lvds") + (() if v2 else ("mmc@ff390000",)):
        for p in find(prefix):
            if v3 and p.split("/")[-1] == "i2c@ff180000":
                continue
            if v4 and p.split("/")[-1] == "tsadc@ff280000":
                continue
            if v6 and p.split("/")[-1] == "mmc@ff370000":
                continue
            if v7 and p.split("/")[-1] in ("vop@ff460000", "lvds"):
                continue
            if v8 and p.split("/")[-1] == "gpu@ff400000":
                continue
            if v10 and p.split("/")[-1] == "mmc@ff380000":
                continue
            if "compatible" in nodes[p]:
                need(not enabled(nodes, p), p + " must be disabled")
    otg = find("usb@ff300000")
    need(len(otg) == 1, "OTG controller not found")
    for p in otg:
        need(enabled(nodes, p), "OTG controller not enabled")
        # v9: "otg" (init picks the role through the role switch), starting as a device
        want_dr = "otg" if v9 else "peripheral"
        need(s(nodes[p].get("dr_mode")) == want_dr, "OTG dr_mode is not %s" % want_dr)
        need(s(nodes[p].get("role-switch-default-mode")) == "peripheral", "OTG must start as a device (role-switch-default-mode)")
        need("vbus-supply" not in nodes[p], "OTG must not switch a VBUS supply (none is described for this board)")
        need("usb-role-switch" in nodes[p], "OTG has no usb-role-switch")
    vd = [p for p in nodes if p.startswith("/reserved-memory/vendor-dtb@")]
    need(len(vd) == 1, "vendor-dtb reservation missing")
    for p in vd:
        need(nodes[p].get("reg") == struct.pack(">IIII", 0, 0x08300000, 0, 0x20000),
             "vendor-dtb reservation is not 0x08300000 + 128 KiB")
        need("no-map" in nodes[p], "vendor-dtb reservation is not no-map")
    boot = s(nodes.get("/chosen", {}).get("bootargs")) or ""
    for tok in ("console=ttyS2,1500000n8", "clk_ignore_unused", "pd_ignore_unused", "rdinit=/init", "panic=5", "cpuidle.off=1", "hy300.cap=240"):
        need(tok in boot.split(), "bootargs lacks " + tok)

    for b in bad:
        print("FAIL:", b)
    print("check_dtb: %d enabled nodes, %s" % (len(en), "OK" if not bad else "%d failures" % len(bad)))
    return 0 if not bad else 1


if __name__ == "__main__":
    sys.exit(main())
