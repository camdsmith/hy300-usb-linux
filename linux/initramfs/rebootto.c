/*
 * rebootto fastboot|loader|recovery: restart into the factory U-Boot's fastboot or
 * Loader (rockusb) mode, or (TXCZ board only) into the `recovery` partition.
 *
 * The kernel's syscon-reboot-mode driver (px30.dtsi, pmugrf offset 0x200)
 * writes the matching flag (BOOT_FASTBOOT / BOOT_BL_DOWNLOAD / BOOT_RECOVERY) to the boot-mode
 * register, and the factory U-Boot reads it on the next start. Nothing is
 * written to storage. "normal" is deliberately not offered: it would boot
 * Android, which writes to the eMMC on its own.
 *
 * recovery (the TXCZ board's USB-stick boot): 0x5242C303 makes its U-Boot boot
 * `recovery` once ("recovery (cmd)"), with the device tree from that image's `second` (a
 * key-selected recovery would get Android's tree instead), and it writes 0x5242C300 back, so
 * the next start is Android again. misc is not touched (an AOSP `reboot recovery` writes
 * "boot-recovery" there, which makes every later start go to recovery). Refused unless the
 * running tree is the TXCZ board's. CPUs 3, 2, 1 go down through BL31 first, as park-maskrom does
 * on that board (resets with cores 1-3 up leave the next start dead until a mains cycle).
 */
#include <fcntl.h>
#include <linux/reboot.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

static int is_unit3(void)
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
		if (!strcmp(b + i, "hy300,txcz-unit3"))
			return 1;
	return 0;
}

int main(int argc, char **argv)
{
	if (argc != 2 || (strcmp(argv[1], "fastboot") && strcmp(argv[1], "loader") &&
			  strcmp(argv[1], "recovery"))) {
		fprintf(stderr, "usage: rebootto fastboot|loader|recovery\n");
		return 2;
	}
	int u3 = is_unit3();
	if (!strcmp(argv[1], "recovery") && !u3) {
		printf("STOP: recovery is for unit 3 only (no hy300,txcz-unit3 in /proc/device-tree/compatible)\n");
		return 3;
	}
	sync();
	if (u3) {
		for (int c = 3; c >= 1; c--) {
			char p[64];
			snprintf(p, sizeof p, "/sys/devices/system/cpu/cpu%d/online", c);
			int fd = open(p, O_WRONLY);
			if (fd >= 0) {
				if (write(fd, "0", 1) != 1)
					perror(p);
				close(fd);
			}
		}
		printf("rebootto: cpus 1-3 offline, restarting into %s\n", argv[1]);
		fflush(stdout);
		sleep(1);
	}
	return (int)syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2,
			    LINUX_REBOOT_CMD_RESTART2, argv[1]);
}
