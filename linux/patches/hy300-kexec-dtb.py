#!/usr/bin/env python3
"""Lets kexecboot hand a new device tree to the kernel it starts (run by linux/build.sh).

    python3 -I hy300-kexec-dtb.py /path/to/linux-6.18.x       exit 0 = patched (or already)

kexecboot (linux/initramfs/kexecboot.c) tries a new kernel from memory, with nothing written to the projector. On
arm64 the next kernel always gets a copy of the device tree that is in use now, so a changed tree could not be tried
that way. With this patch, a file passed in the place of the initrd becomes the new tree if it is one (magic d00dfeed,
a sound header, and not longer than the file). No initrd goes to the next kernel then. Ours do not need one, because
their startup system is built in. A real initrd is passed on as before.

kexecboot only passes a tree if the running kernel has hy300.kexecdtb=1 in its command line (linux/kernel.fragment).
That word is there to say that this patch is in the kernel.

Every edit must find its place in the source exactly once, or the build stops.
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
	/* %s replaces the one in use (our kernels need no initrd) */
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
