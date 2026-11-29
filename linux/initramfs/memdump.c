/*
 * memdump PHYS LEN: copy LEN bytes of physical memory to stdout, read-only.
 *
 * Used once, to copy the vendor kernel device tree that the factory U-Boot
 * leaves at 0x08300000 (reserved no-map in our device tree, so the kernel
 * never touches it). Opens /dev/mem O_RDONLY and maps PROT_READ only.
 * Page-aligned arguments, at most 1 MiB.
 */
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	unsigned long phys, len, i;
	long pg = sysconf(_SC_PAGESIZE);
	const volatile uint32_t *src;
	uint32_t *buf;
	void *map;
	int fd;

	if (argc != 3) {
		fprintf(stderr, "usage: memdump PHYS LEN\n");
		return 2;
	}
	phys = strtoul(argv[1], NULL, 0);
	len = strtoul(argv[2], NULL, 0);
	if (pg <= 0 || phys % pg || len % pg || len == 0 || len > (1UL << 20)) {
		fprintf(stderr, "memdump: PHYS and LEN must be page aligned, 0 < LEN <= 1 MiB\n");
		return 2;
	}
	fd = open("/dev/mem", O_RDONLY | O_SYNC);
	if (fd < 0) {
		perror("memdump: open /dev/mem");
		return 1;
	}
	map = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, (off_t)phys);
	if (map == MAP_FAILED) {
		perror("memdump: mmap");
		return 1;
	}
	buf = malloc(len);
	if (!buf)
		return 1;
	src = map;
	for (i = 0; i < len / 4; i++)
		buf[i] = src[i];
	if (fwrite(buf, 1, len, stdout) != len)
		return 1;
	return 0;
}
