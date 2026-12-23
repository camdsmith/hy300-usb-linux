/*
 * kexecboot: start a second Linux kernel from this one (kexec_file_load), on the two known boards only.
 *
 *   kexecboot IMAGE [DTB [CMDLINE]]      load the arm64 Image IMAGE and jump to it (no return on success)
 *   kexecboot -n IMAGE [DTB [CMDLINE]]   load and check only, then unload (nothing is started)
 *
 * The desktop route over USB: the boot ROM loads at most ~7 MiB over USB, too small
 * for the desktop kernel (display + USB network + ext4 + NBD). So the small mininet kernel is
 * loaded from MaskROM as before, receives the desktop kernel over the USB network into RAM, and
 * this tool starts it. Nothing is written to any storage.
 *
 * The new kernel gets this kernel's own device tree (kexec_file_load on arm64 copies the boot
 * FDT and refreshes /chosen) and its built-in initramfs and command line (CMDLINE_FORCE), so no
 * initrd and an empty command line are passed. CPUs 1-3 are stopped through PSCI by the kernel.
 * CMDLINE: becomes /chosen/bootargs of the new kernel's tree (its /proc/cmdline stays the forced
 * one). init reads the stock profile from there, so "androidboot.storagemedia=emmc" makes a kernel
 * started this way behave as if the projector's own bootloader had started it: the way to try a
 * new kernel or tree from RAM on an installed projector before it goes into `recovery`.
 * DTB: a device tree for the new kernel instead, passed in the initrd slot, which the
 * running kernel uses as the base tree (linux/patches/hy300-kexec-dtb.py). Refused unless the
 * running kernel's command line has hy300.kexecdtb=1 (desk3 builds with that patch), so an
 * unpatched kernel never receives a tree it would take for an initrd.
 *
 * Refuses unless: the running tree is the TXCZ board's (compatible hy300,txcz-unit3) or the Q2707
 * board's (hy300,q2707-unit2); IMAGE is a regular file of 1..64 MiB carrying the
 * arm64 Image magic "ARM\x64" at offset 0x38; a DTB must carry the same board compatible as the
 * running tree (one board's tree never reaches the other: their pins differ).
 */
#include <fcntl.h>
#include <linux/reboot.h>
#include <stdio.h>
#include <string.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

#ifndef KEXEC_FILE_UNLOAD
#define KEXEC_FILE_UNLOAD 0x1
#endif
#ifndef KEXEC_FILE_NO_INITRAMFS
#define KEXEC_FILE_NO_INITRAMFS 0x4
#endif

static const char *BOARDS[] = {"hy300,txcz-unit3", "hy300,q2707-unit2"};

/* the running tree's board compatible, or NULL if it is neither known board */
static const char *board(void)
{
	char b[512];
	int fd = open("/proc/device-tree/compatible", O_RDONLY);
	if (fd < 0)
		return NULL;
	ssize_t n = read(fd, b, sizeof b - 1);
	close(fd);
	if (n <= 0)
		return NULL;
	b[n] = 0;
	for (ssize_t i = 0; i < n; i += strlen(b + i) + 1)
		for (unsigned k = 0; k < sizeof BOARDS / sizeof BOARDS[0]; k++)
			if (!strcmp(b + i, BOARDS[k]))
				return BOARDS[k];
	return NULL;
}

/* does the blob in fd (size n) contain the NUL-terminated string s? */
static int blob_has(int fd, off_t n, const char *s)
{
	static char buf[1 << 20];
	ssize_t got = pread(fd, buf, n < (off_t)sizeof buf ? n : (off_t)sizeof buf, 0);
	size_t l = strlen(s) + 1;
	for (ssize_t i = 0; got > 0 && i + (ssize_t)l <= got; i++)
		if (!memcmp(buf + i, s, l))
			return 1;
	return 0;
}

int main(int argc, char **argv)
{
	int dry = argc >= 2 && !strcmp(argv[1], "-n");
	int na = argc - 1 - dry;
	if (na < 1 || na > 3) {
		fprintf(stderr, "usage: kexecboot [-n] IMAGE [DTB [CMDLINE]]\n");
		return 2;
	}
	const char *img = argv[1 + dry];
	const char *dtb = na >= 2 ? argv[2 + dry] : NULL;
	const char *cmd = na == 3 ? argv[3 + dry] : "";
	if (strlen(cmd) > 1024) {
		printf("STOP: command line longer than 1024 bytes\n");
		return 3;
	}
	const char *bd = board();
	if (!bd) {
		printf("STOP: not a known board's tree (no hy300,txcz-unit3 or hy300,q2707-unit2 in /proc/device-tree/compatible)\n");
		return 3;
	}
	int fd = open(img, O_RDONLY);
	struct stat st;
	if (fd < 0 || fstat(fd, &st) || !S_ISREG(st.st_mode)) {
		printf("STOP: %s is not a readable regular file\n", img);
		return 3;
	}
	if (st.st_size < 0x40 || st.st_size > (64 << 20)) {
		printf("STOP: %s is %lld bytes (want 64 B .. 64 MiB)\n", img, (long long)st.st_size);
		return 3;
	}
	unsigned char h[0x40];
	if (pread(fd, h, sizeof h, 0) != (ssize_t)sizeof h || memcmp(h + 0x38, "ARM\x64", 4)) {
		printf("STOP: %s has no arm64 Image magic at 0x38\n", img);
		return 3;
	}
	printf("kexecboot: %s, %lld bytes, arm64 Image, on %s\n", img, (long long)st.st_size, bd);
	int dfd = -1;
	if (dtb) {
		char cl[2048];
		int cfd = open("/proc/cmdline", O_RDONLY);
		ssize_t cn = cfd >= 0 ? read(cfd, cl, sizeof cl - 1) : -1;
		if (cfd >= 0)
			close(cfd);
		cl[cn > 0 ? cn : 0] = 0;
		if (!strstr(cl, "hy300.kexecdtb=1")) {
			printf("STOP: this kernel cannot hand over a device tree (no hy300.kexecdtb=1 in /proc/cmdline)\n");
			return 3;
		}
		struct stat ds;
		unsigned char m[8];
		dfd = open(dtb, O_RDONLY);
		if (dfd < 0 || fstat(dfd, &ds) || !S_ISREG(ds.st_mode) || ds.st_size < 64 || ds.st_size > (1 << 20) ||
		    pread(dfd, m, 8, 0) != 8 || memcmp(m, "\xd0\x0d\xfe\xed", 4) ||
		    ((unsigned)m[4] << 24 | m[5] << 16 | m[6] << 8 | m[7]) > (unsigned long long)ds.st_size) {
			printf("STOP: %s is not a device tree blob (magic d00dfeed, 64 B .. 1 MiB, totalsize within the file)\n", dtb);
			return 3;
		}
		if (!blob_has(dfd, ds.st_size, bd)) {
			printf("STOP: %s is not a %s tree (the board running now)\n", dtb, bd);
			return 3;
		}
		printf("kexecboot: device tree %s, %lld bytes, %s\n", dtb, (long long)ds.st_size, bd);
	}
	fflush(stdout);
	if (cmd[0])
		printf("kexecboot: command line for the new tree: %s\n", cmd);
	if (syscall(SYS_kexec_file_load, fd, dfd, (unsigned long)strlen(cmd) + 1, cmd, dtb ? 0UL : (unsigned long)KEXEC_FILE_NO_INITRAMFS)) {
		perror("kexec_file_load");
		return 4;
	}
	printf("kexecboot: loaded\n");
	if (dry) {
		if (syscall(SYS_kexec_file_load, -1, -1, 0UL, NULL, (unsigned long)KEXEC_FILE_UNLOAD))
			perror("kexec unload");
		else
			printf("kexecboot: dry run, unloaded again (nothing started)\n");
		return 0;
	}
	printf("kexecboot: starting it now\n");
	fflush(stdout);
	sync();
	reboot(LINUX_REBOOT_CMD_KEXEC);
	perror("reboot(KEXEC)");
	return 5;
}
