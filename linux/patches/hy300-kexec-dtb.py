#!/usr/bin/env python3
"""kexec_file_load: a device tree passed in the initrd slot replaces the boot device tree.

    python3 -I hy300-kexec-dtb.py /path/to/linux-6.18.x       exit 0 = patched (or already)

HY300 unit 3, 27 Nov 2026. The desktop kernel (desk3) is started by kexec from a small kernel the
boot ROM loads, and arm64's kexec_file_load always hands the next kernel a copy of the RUNNING
kernel's boot FDT, so every device tree change (Wi-Fi, memory size) needed a new boot-ROM payload
and a mains cycle. With this patch, an initrd file that is a valid FDT (magic d00dfeed, header
checks, size within the file) becomes the base tree instead, and no initrd is passed on (the
desk kernels carry their initramfs built in). Any other initrd behaves exactly as before.
/bin/kexecboot only passes a tree when the running kernel's command line says hy300.kexecdtb=1
(desk3.fragment), i.e. when this patch is in it.
Every edit must find its anchor exactly once, or the build stops.
"""
import os
import sys

TAG = "HY300: a device tree passed as the kexec_file initrd"


def once(src, a):
    n = src.count(a)
    if n != 1:
        sys.exit("hy300-kexec-dtb: anchor found %d times: %r" % (n, a[:60]))


def main(root):
    p = os.path.join(root, "drivers/of/kexec.c")
    src = open(p).read()
    if TAG in src:
        print("hy300-kexec-dtb: already applied")
        return 0
    a1 = """	void *fdt;
	int ret, chosen_node, len;
	const void *prop;
	size_t fdt_size;

	fdt_size = fdt_totalsize(initial_boot_params) +"""
    once(src, a1)
    src = src.replace(a1, """	void *fdt;
	int ret, chosen_node, len;
	const void *prop;
	size_t fdt_size;
	/* %s replaces the boot device tree (desk kernels: built-in initramfs) */
	const void *base_fdt = initial_boot_params;

	if (image->initrd_buf && image->initrd_buf_len >= sizeof(struct fdt_header) &&
	    fdt_magic(image->initrd_buf) == FDT_MAGIC && !fdt_check_header(image->initrd_buf) &&
	    fdt_totalsize(image->initrd_buf) <= image->initrd_buf_len) {
		base_fdt = image->initrd_buf;
		initrd_load_addr = 0;
		initrd_len = 0;
		pr_info("kexec: device tree from the initrd file (%%u bytes) replaces the boot tree\\n",
			fdt_totalsize(base_fdt));
	}

	fdt_size = fdt_totalsize(base_fdt) +""" % TAG)
    a2 = "	ret = fdt_open_into(initial_boot_params, fdt, fdt_size);\n"
    once(src, a2)
    src = src.replace(a2, "	ret = fdt_open_into(base_fdt, fdt, fdt_size);\n")
    open(p, "w").write(src)
    print("hy300-kexec-dtb: patched of_kexec_alloc_and_setup_fdt")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
