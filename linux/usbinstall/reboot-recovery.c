/*
 * reboot-recovery: restart the projector into its `recovery` partition, once. hy300-stickboot.sh runs this inside
 * Android's recovery, right after it has written our kernel into that partition.
 *
 *   reboot-recovery --restart-now      (the flag is there so that nobody starts it by accident)
 *
 * Why not `reboot recovery`: that goes through Android's init, which first writes "boot-recovery" into an empty boot
 * message (the `misc` partition). The projector's bootloader (U-Boot) never clears it, so every later start would go to
 * recovery. This asks the kernel directly instead. Android's kernel then writes 0x5242c303 into the chip's boot-mode
 * register (its driver syscon-reboot-mode, offset 0x200), U-Boot finds that value, starts `recovery` once and puts the
 * normal value back. `misc` is not touched.
 *
 * linux/usbinstall/make-stickboot.sh compiles it.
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
