/*
 * reboot-recovery: one restart into the vendor U-Boot's `recovery`, through the boot-mode register
 * only (HY300 unit 3 stick boot, 28 Nov 2026). Run by hy300-stickboot.sh inside the STOCK recovery.
 *
 * Why not `reboot recovery`: that goes through Android's init, which writes "boot-recovery" into an
 * empty boot message (misc) first. The vendor U-Boot never clears it, so every later power-on started
 * recovery: the 26 Nov trap. This calls the kernel directly. The vendor kernel's reboot-mode node
 * (syscon-reboot-mode, offset 0x200: mode-recovery = 0x5242c303, the same as ours) writes the register;
 * U-Boot boots `recovery` once and writes the normal value back. misc is not touched here.
 *
 *   reboot-recovery --restart-now      (the flag guards against running it by accident)
 *
 * Build: zig cc -target aarch64-linux-musl -static -O2 -s (linux/usbinstall/make-stickboot.sh).
 */
#include <linux/reboot.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	if (argc != 2 || strcmp(argv[1], "--restart-now") != 0) {
		fprintf(stderr, "usage: reboot-recovery --restart-now\n");
		return 2;
	}
	sync();
	printf("reboot-recovery: restarting into recovery (boot-mode register, once)\n");
	fflush(stdout);
	sleep(1);
	sync();
	syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2, LINUX_REBOOT_CMD_RESTART2, "recovery");
	perror("reboot-recovery: reboot");
	return 1;
}
