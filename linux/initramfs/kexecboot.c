/*
 * kexecboot: try a new kernel, or a new device tree, from memory. Nothing is written to the projector: if the new one
 * does not work, switch the projector off and on, and it starts as it did before.
 *
 *   kexecboot IMAGE [DTB [CMDLINE]]      start the kernel IMAGE now (does not come back if that works)
 *   kexecboot -n IMAGE [DTB [CMDLINE]]   only load and check it, then drop it again (nothing is started)
 *
 * IMAGE is out/kernel/Image. Its startup system and its command line are built in, so neither is passed on here. The
 * running kernel stops the other three processor cores by itself before it jumps.
 *
 * DTB is a new device tree, out/kernel/rk3326-hy300-txcz.dtb. Without one, the new kernel gets the tree that is in use
 * now. On arm64, Linux can only pass on its own tree, so ours has a patch that takes a new one in the place of an
 * initrd (linux/patches/hy300-kexec-dtb.py). A kernel without the patch would take the tree for an initrd. That is why
 * a tree is only passed on if the running kernel has hy300.kexecdtb=1 in its command line (linux/kernel.fragment).
 *
 * CMDLINE goes into the new kernel's /proc/device-tree/chosen/bootargs. Nothing here reads it: the kernel uses the line
 * that is built in, and /proc/cmdline shows that one. It is there for trials of your own.
 *
 * It stops unless
 *   - this is the TXCZ board (hy300,txcz in the device tree that is in use now);
 *   - IMAGE is a file of at most 64 MiB with the mark of an arm64 kernel ("ARM\x64" at 0x38);
 *   - DTB is a device tree of at most 1 MiB for this same board. Another board's tree would drive the wrong pins.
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

#define BOARD "hy300,txcz"

/* is this the TXCZ board, by the device tree in use now? */
static int is_txcz(void)
{
	char b[512];
	int fd = open("/proc/device-tree/compatible", O_RDONLY);
	if (fd < 0)
		return 0;
	ssize_t n = read(fd, b, sizeof b - 1);
	close(fd);
	if (n <= 0)
		return 0;
	b[n] = 0;
	for (ssize_t i = 0; i < n; i += strlen(b + i) + 1)
		if (!strcmp(b + i, BOARD))
			return 1;
	return 0;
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
	if (!is_txcz()) {
		printf("STOP: not the TXCZ board (no " BOARD " in /proc/device-tree/compatible)\n");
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
	printf("kexecboot: %s, %lld bytes, arm64 Image\n", img, (long long)st.st_size);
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
		if (!blob_has(dfd, ds.st_size, BOARD)) {
			printf("STOP: %s is not a tree for the TXCZ board (no " BOARD " in it)\n", dtb);
			return 3;
		}
		printf("kexecboot: device tree %s, %lld bytes\n", dtb, (long long)ds.st_size);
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
