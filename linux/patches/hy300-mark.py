#!/usr/bin/env python3
"""Add the HY300 bring-up breadcrumb to a Linux 6.18 source tree (run by build.sh).

    python3 -I hy300-mark.py /path/to/linux-6.18.x        exit 0 = patched (or already)

Why (24 Nov evening): with no serial port, a kernel that hangs before its USB gadget is
up says nothing; the stub's watchdog just brings the board back after 33 s. PMU GRF
OS_REG1 (0xff010204) survives that reset and the whole boot chain (measured: bl33-osw
wrote 0xC0DE01A7, bl33-osr0/5/10 read back 7, 13, 0). So the kernel writes
0xC0DE0000 | mark there as it goes, and the readers report the last mark afterwards.

Marks (15 bits; linux/mark_decode.py names them):
  0x0001-0x0007  setup_arch: FDT scanned, memblock, paging, bootmem, early_ioremap_reset,
                 before smp_init_cpus, end
  0x0010-0x0019  start_kernel: after setup_arch, mm_core_init, sched_init, init_IRQ,
                 softirq_init, timekeeping_init, time_init, console_init, calibrate_delay,
                 before rest_init
  0x0020-0x0026  kernel_init: kthreadd ready, smp_prepare_cpus, workqueue_init,
                 pre-SMP initcalls, smp_init, sched_init_smp
  0x0030-0x0039  do_basic_setup done, console_on_rootfs, kernel_init_freeable done,
                 async_synchronize_full, free_initmem, mark_readonly, before /init,
                 0x39 /init could not be started, 0x3a /init started (it writes 0x3000+ next)
  0x0100 + 2n    initcall number n entered;   0x0101 + 2n   initcall n returned
                 (n = its position in System.map between __initcall_start and __initcall_end)
  0x2001-0x200a  inside dwc2_driver_probe (each = "about to do" the next step);
  0x2101-0x2104  inside the USB PHY's power_on
  0x3000-0x3fff  written by /init itself (linux/initramfs/init)
  0x4000-0x7fff  FROZEN diagnostic word from hy300_irq_selftest(): the tick counter did
                 not advance during a 100 ms busy-wait after sched_init_smp, so timer
                 interrupts are not arriving; bits 0-13 are the timer and GIC state
                 (linux/mark_decode.py prints them) and no later mark overwrites it.
Only on the projector: the marks are armed when the flat tree's root is compatible with
"hy300,q2707-unit2", so the same Image still runs under QEMU (it prints the count instead).
Every edit below must find its anchor exactly once, or the build stops.
"""
import os
import sys

MARK_C = r'''// SPDX-License-Identifier: GPL-2.0
/*
 * HY300 unit 2 bring-up breadcrumb: the last boot stage reached, kept in PMU GRF
 * OS_REG1 (0xff010204), which survives a watchdog reset. See linux/patches/hy300-mark.py
 * in the bring-up repo for the mark numbers.
 */
#include <linux/delay.h>
#include <linux/hy300_mark.h>
#include <linux/init.h>
#include <linux/io.h>
#include <linux/irqflags.h>
#include <linux/jiffies.h>
#include <linux/of_fdt.h>
#include <linux/printk.h>
#include <asm/early_ioremap.h>
#include <asm/sysreg.h>

#define HY300_PMUGRF	0xff010000UL
#define HY300_OS_REG1	0x204
#define HY300_MAGIC	0xc0de0000U

static void __iomem *hy300_base;	/* NULL: not this board */
static bool hy300_early __initdata;
static bool hy300_frozen;
u32 hy300_mark_last;
u32 hy300_initcalls;

void hy300_mark(u32 v)
{
	if (hy300_frozen)
		return;
	hy300_mark_last = v;
	if (hy300_base)
		writel(HY300_MAGIC | (v & 0x7fff), hy300_base + HY300_OS_REG1);
}

/* setup_arch(), after setup_machine_fdt(): the early fixmap is up, the FDT is scanned */
void __init hy300_mark_early_init(void)
{
	if (!of_flat_dt_is_compatible(of_get_flat_dt_root(), "hy300,q2707-unit2"))
		return;
	hy300_base = early_ioremap(HY300_PMUGRF, 0x1000);
	hy300_early = hy300_base != NULL;
}

/* start_kernel(), after mm_core_init(): a permanent mapping replaces the early one */
void __init hy300_mark_late_init(void)
{
	void __iomem *p, *old = hy300_base;

	if (!hy300_early)
		return;
	p = ioremap(HY300_PMUGRF, 0x1000);
	if (!p)
		return;
	hy300_base = p;
	early_iounmap(old, 0x1000);
	hy300_early = false;
}

/*
 * kernel_init_freeable(), after sched_init_smp(): do timer interrupts arrive? Busy-wait
 * 100 ms on the counter and see whether jiffies moved. If not, leave the timer and GIC
 * state as a frozen diagnostic word (bit 14 set) instead of the progress marks:
 *   0 IRQs unmasked    1 CNTP.ENABLE     2 CNTP.IMASK      3 CNTP.ISTATUS
 *   4 CNTV.ENABLE      5 CNTV.ISTATUS    6 PPI30 enabled   7 PPI30 pending
 *   8 PPI27 enabled    9 PPI27 pending  10 GICD_CTLR.0    11 GICC_CTLR.0
 *  12 GICC_PMR != 0   13 GICC_HPPIR names a real interrupt
 * (PPI 30 = non-secure physical timer, 27 = virtual timer; GIC-400 at 0xff131000.)
 */
void __init hy300_irq_selftest(void)
{
	unsigned long j0 = jiffies, j1;
	u64 cntp, cntv;
	u32 w = 0x4000;
	void __iomem *gicd, *gicc;

	mdelay(100);
	j1 = jiffies;
	cntp = read_sysreg(cntp_ctl_el0);
	cntv = read_sysreg(cntv_ctl_el0);
	pr_info("hy300: irq selftest: jiffies moved %lu in 100 ms (%s), cntp_ctl 0x%llx cntv_ctl 0x%llx, irqs %s\n",
		j1 - j0, j1 != j0 ? "ticks ok" : "NO TICKS", cntp, cntv, irqs_disabled() ? "masked" : "unmasked");
	if (j1 != j0 || !hy300_base)
		return;
	if (!irqs_disabled())
		w |= BIT(0);
	w |= (cntp & 7) << 1;
	w |= (cntv & 1) << 4 | ((cntv >> 2) & 1) << 5;
	gicd = ioremap(0xff131000, 0x1000);
	gicc = ioremap(0xff132000, 0x1000);
	if (gicd && gicc) {
		u32 en = readl(gicd + 0x100), pend = readl(gicd + 0x200);

		w |= ((en >> 30) & 1) << 6 | ((pend >> 30) & 1) << 7;
		w |= ((en >> 27) & 1) << 8 | ((pend >> 27) & 1) << 9;
		w |= (readl(gicd) & 1) << 10 | (readl(gicc) & 1) << 11;
		if (readl(gicc + 0x4) & 0xff)
			w |= BIT(12);
		if ((readl(gicc + 0x18) & 0x3ff) < 1020)
			w |= BIT(13);
	}
	hy300_mark(w);
	hy300_frozen = true;
}
'''

MARK_H = r'''/* SPDX-License-Identifier: GPL-2.0 */
#ifndef _LINUX_HY300_MARK_H
#define _LINUX_HY300_MARK_H
#include <linux/types.h>
extern u32 hy300_mark_last;
extern u32 hy300_initcalls;
void hy300_mark(u32 v);
void hy300_mark_early_init(void);
void hy300_mark_late_init(void);
void hy300_irq_selftest(void);
#endif
'''

INC = "#include <linux/hy300_mark.h>\n"


def edit(path, pairs, include_after):
    s = open(path).read()
    if "hy300_mark" in s:
        return False
    for old, new in pairs:
        if s.count(old) != 1:
            sys.exit("%s: anchor found %d times, wanted once: %r" % (path, s.count(old), old))
        s = s.replace(old, new)
    if s.count(include_after) != 1:
        sys.exit("%s: include anchor %r found %d times" % (path, include_after, s.count(include_after)))
    s = s.replace(include_after, include_after + INC)
    open(path, "w").write(s)
    return True


def after(line, mark, extra=""):
    return (line, line + extra + "\thy300_mark(%s);\n" % mark)


def main(k):
    open(os.path.join(k, "init/hy300_mark.c"), "w").write(MARK_C)
    open(os.path.join(k, "include/linux/hy300_mark.h"), "w").write(MARK_H)
    mk = os.path.join(k, "init/Makefile")
    s = open(mk).read()
    if "hy300_mark.o" not in s:
        open(mk, "a").write("obj-y                          += hy300_mark.o\n")

    a = edit(os.path.join(k, "arch/arm64/kernel/setup.c"), [
        after("\tsetup_machine_fdt(__fdt_pointer);\n", "0x01", "\thy300_mark_early_init();\n"),
        after("\tarm64_memblock_init();\n", "0x02"),
        after("\n\tpaging_init();\n", "0x03"),
        after("\n\tbootmem_init();\n", "0x04"),
        after("\tearly_ioremap_reset();\n", "0x05"),
        ("\tsmp_init_cpus();\n\tsmp_build_mpidr_hash();\n",
         "\thy300_mark(0x06);\n\tsmp_init_cpus();\n\tsmp_build_mpidr_hash();\n\thy300_mark(0x07);\n"),
    ], "#include <linux/init.h>\n")

    b = edit(os.path.join(k, "init/main.c"), [
        after("\tsetup_arch(&command_line);\n", "0x10"),
        after("\tmm_core_init();\n", "0x11", "\thy300_mark_late_init();\n"),
        after("\n\tsched_init();\n", "0x12"),
        after("\tinit_IRQ();\n", "0x13"),
        after("\tsoftirq_init();\n", "0x14"),
        after("\ttimekeeping_init();\n", "0x15"),
        after("\n\ttime_init();\n", "0x16"),
        after("\tconsole_init();\n", "0x17"),
        after("\tcalibrate_delay();\n", "0x18"),
        ("\n\trest_init();\n", "\n\thy300_mark(0x19);\n\trest_init();\n"),
        after("\twait_for_completion(&kthreadd_done);\n", "0x20"),
        after("\tsmp_prepare_cpus(setup_max_cpus);\n", "0x21"),
        after("\n\tworkqueue_init();\n", "0x22"),
        after("\n\tdo_pre_smp_initcalls();\n", "0x23"),
        after("\n\tsmp_init();\n", "0x25"),
        ("\tsched_init_smp();\n", "\tsched_init_smp();\n\thy300_mark(0x26);\n\thy300_irq_selftest();\n"),
        after("\n\tdo_basic_setup();\n", "0x30"),
        after("\tconsole_on_rootfs();\n", "0x31"),
        ("\n\tkernel_init_freeable();\n\t/* need to finish all async __init code before freeing the memory */\n\tasync_synchronize_full();\n",
         "\n\tkernel_init_freeable();\n\thy300_mark(0x33);\n\t/* need to finish all async __init code before freeing the memory */\n\tasync_synchronize_full();\n\thy300_mark(0x34);\n"),
        after("\tfree_initmem();\n", "0x36"),
        after("\tmark_readonly();\n", "0x37"),
        ("\t\tret = run_init_process(ramdisk_execute_command);\n",
         "\t\tpr_info(\"hy300: %u initcalls ran, last mark 0x%x\\n\", hy300_initcalls, hy300_mark_last);\n"
         "\t\thy300_mark(0x38);\n\t\tret = run_init_process(ramdisk_execute_command);\n\t\thy300_mark(ret ? 0x39 : 0x3a);\n"),
        ("\tret = fn();\n",
         "\thy300_mark(0x100 + 2 * hy300_initcalls);\n\tret = fn();\n\thy300_mark(0x101 + 2 * hy300_initcalls);\n\thy300_initcalls++;\n"),
    ], "#include <linux/init.h>\n")
    def before(line, mark):
        return (line, "\thy300_mark(%s);\n" % mark + line)
    c = edit(os.path.join(k, "drivers/usb/dwc2/platform.c"), [
        before("\tretval = dwc2_lowlevel_hw_init(hsotg);\n", "0x2001"),
        before("\tretval = dwc2_lowlevel_hw_enable(hsotg);\n", "0x2002"),
        before("\thsotg->needs_byte_swap = dwc2_check_core_endianness(hsotg);\n", "0x2003"),
        before("\tretval = dwc2_check_core_version(hsotg);\n", "0x2004"),
        before("\tretval = dwc2_core_reset(hsotg, false);\n", "0x2005"),
        before("\tretval = dwc2_get_hwparams(hsotg);\n", "0x2006"),
        before("\tretval = dwc2_init_params(hsotg);\n", "0x2007"),
        before("\tretval = dwc2_drd_init(hsotg);\n", "0x2008"),
        ("\t\tretval = dwc2_gadget_init(hsotg);\n", "\t\thy300_mark(0x2009);\n\t\tretval = dwc2_gadget_init(hsotg);\n\t\thy300_mark(0x200a);\n"),
    ], "#include <linux/kernel.h>\n")
    d = edit(os.path.join(k, "drivers/phy/rockchip/phy-rockchip-inno-usb2.c"), [
        ("\tif (!rport->suspended)\n\t\treturn 0;\n\n\tret = clk_prepare_enable(rphy->clk480m);\n\tif (ret)\n\t\treturn ret;\n\n\tret = property_enable(base, &rport->port_cfg->phy_sus, false);\n",
         "\tif (!rport->suspended)\n\t\treturn 0;\n\n\thy300_mark(0x2101);\n\tret = clk_prepare_enable(rphy->clk480m);\n\tif (ret)\n\t\treturn ret;\n\n\thy300_mark(0x2102);\n\tret = property_enable(base, &rport->port_cfg->phy_sus, false);\n"),
        ("\t * remain powered.\n\t */\n\tret = rockchip_usb2phy_reset(rphy);\n\tif (ret)\n\t\treturn ret;\n",
         "\t * remain powered.\n\t */\n\thy300_mark(0x2103);\n\tret = rockchip_usb2phy_reset(rphy);\n\tif (ret)\n\t\treturn ret;\n\thy300_mark(0x2104);\n"),
    ], "#include <linux/kernel.h>\n")
    print("hy300-mark: setup.c %s, main.c %s, dwc2 %s, usb2phy %s" % tuple("patched" if x else "already patched" for x in (a, b, c, d)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
