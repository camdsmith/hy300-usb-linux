/*
 * hy300panel: bring up the HY300 (RK3326, board Q2707_V10) LCD panel the way the stock
 * U-Boot does, from Linux userland. Nothing here touches storage.
 *
 *   hy300panel id      reset pulse, then read the panel's ID byte (no writes to the panel)
 *   hy300panel init    reset pulse, read the ID, then send the setup words for that ID
 *
 * Decoded 25 Nov from unit 2's own U-Boot (uboot partition, code at 0x00200000):
 *   panel prepare 0x26aaec, 16-bit SPI write 0x269cbc, 8-bit SPI write 0x269c38,
 *   8-bit SPI read 0x26a9d0, setup tables 0x26aa78 / 0x26aa94 / 0x26aac0.
 * Order there: enable asserted, prepare delay 20 ms, reset asserted 150 ms, released,
 * init delay 60 ms; then, hard-coded (the device tree has no init sequence):
 *   cs=1; write16(0x0008); cs=0; write8(0x85); id = read8(); cs=1;
 *   id 0x8a: write16 0x0068 0x08aa 0x0008 0x03d1
 *   id 0x48: write16 0x0004 0x0197
 *   id 0x0a: write16 0x0068 0x0eaa 0x0008 0x03d5
 * write16: scl=1, 30 us, cs=0, 16 bits MSB first (sdi=bit, scl=0, 15 us, scl=1, 15 us), cs=1.
 * write8 / read8: the same with 1 us half periods and cs left alone; read8 turns sdi into an
 * input, waits 15 us, clocks 8 bits (scl=0, 1 us, scl=1, 1 us, sample), then sdi back to output.
 *
 * Pins, all GPIO3 (0xff270000; data 0x00, direction 0x04, input 0x50), the vendor tree's
 * spi-cs/sdi/scl-gpios and reset-gpios (all physical levels below, active high except reset):
 *   cs B3 = bit 11, sdi B4 = bit 12, scl B7 = bit 15, panel reset C0 = bit 16 (low = reset).
 * The v7 tree muxes these four pins to GPIO (panel_pins) and gives the reset to no driver.
 * Only these four bits of GPIO3 are changed (read-modify-write); the panel enable (GPIO0_A5)
 * is the kernel's (panel-lvds asserts it when the console starts).
 */
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define GPIO3_BASE 0xff270000UL
#define DR 0x00
#define DDR 0x04
#define EXT 0x50
#define CS (1u << 11)
#define SDI (1u << 12)
#define SCL (1u << 15)
#define RST (1u << 16)
#define MINE (CS | SDI | SCL | RST)
#define VENDOR_BLUE (1u << 18)

static volatile uint32_t *g;

static void udelay(long us)
{
	struct timespec t0, t;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	do
		clock_gettime(CLOCK_MONOTONIC, &t);
	while ((t.tv_sec - t0.tv_sec) * 1000000L + (t.tv_nsec - t0.tv_nsec) / 1000 < us);
}

static void mdelay(long ms) { usleep(ms * 1000); }

static void pin(uint32_t bit, int high)
{
	uint32_t v = g[DR / 4];
	g[DR / 4] = high ? (v | bit) : (v & ~bit);
}

static void sdi_dir(int out)
{
	uint32_t v = g[DDR / 4];
	g[DDR / 4] = out ? (v | SDI) : (v & ~SDI);
}

static void write16(unsigned w)
{
	pin(SCL, 1);
	udelay(30);
	pin(CS, 0);
	for (int i = 0; i < 16; i++) {
		pin(SDI, (w >> 15) & 1);
		w <<= 1;
		pin(SCL, 0);
		udelay(15);
		pin(SCL, 1);
		udelay(15);
	}
	pin(CS, 1);
}

static void write8(unsigned w)
{
	for (int i = 0; i < 8; i++) {
		pin(SDI, (w >> 7) & 1);
		w <<= 1;
		pin(SCL, 0);
		udelay(1);
		pin(SCL, 1);
		udelay(1);
	}
}

static unsigned read8(void)
{
	unsigned v = 0;
	sdi_dir(0);
	udelay(15);
	for (int i = 0; i < 8; i++) {
		pin(SCL, 0);
		udelay(1);
		pin(SCL, 1);
		udelay(1);
		v = (v << 1) | ((g[EXT / 4] & SDI) ? 1 : 0);
	}
	sdi_dir(1);
	return v;
}

int main(int argc, char **argv)
{
	int do_init;
	if (argc != 2 || (strcmp(argv[1], "id") && strcmp(argv[1], "init"))) {
		fprintf(stderr, "usage: hy300panel id|init\n");
		return 2;
	}
	do_init = !strcmp(argv[1], "init");
	int fd = open("/dev/mem", O_RDWR | O_SYNC);
	if (fd < 0) {
		perror("/dev/mem");
		return 1;
	}
	void *m = mmap(NULL, 0x1000, PROT_READ | PROT_WRITE, MAP_SHARED, fd, GPIO3_BASE);
	if (m == MAP_FAILED) {
		perror("mmap");
		return 1;
	}
	g = m;
	uint32_t dr0 = g[DR / 4], ddr0 = g[DDR / 4];
	printf("GPIO3 before: data 0x%08x direction 0x%08x input 0x%08x\n", dr0, ddr0, g[EXT / 4]);
	/* 28 Nov: GPIO3_C2 (bit 18) is the vendor panel node's blue-gpios; unit 2's vendor U-Boot leaves it an
	 * output when it starts our kernel from the SD card. No driver of ours owns it and the read-modify-write
	 * below keeps its direction and level, so it is not a reason to stop. */
	if (ddr0 & ~(MINE | VENDOR_BLUE)) {
		/* Another GPIO3 output exists: our read-modify-write could race a kernel driver. */
		printf("STOP: GPIO3 has outputs other than the panel's four pins (direction 0x%08x)\n", ddr0);
		return 3;
	}
	/* idle levels as U-Boot leaves them after probe: cs high, scl high, sdi low; reset asserted */
	g[DR / 4] = (dr0 & ~MINE) | CS | SCL;
	g[DDR / 4] = ddr0 | MINE;
	mdelay(150);                    /* reset held (U-Boot: reset-delay-ms 150) */
	pin(RST, 1);                    /* released */
	mdelay(60);                     /* init-delay-ms 60 */

	pin(CS, 1);
	write16(0x0008);
	pin(CS, 0);
	write8(0x85);
	unsigned id = read8();
	pin(CS, 1);
	printf("panel id 0x%02x\n", id);

	static const unsigned t8a[] = { 0x0068, 0x08aa, 0x0008, 0x03d1 };
	static const unsigned t48[] = { 0x0004, 0x0197 };
	static const unsigned t0a[] = { 0x0068, 0x0eaa, 0x0008, 0x03d5 };
	const unsigned *t = NULL;
	int n = 0;
	if (id == 0x8a) { t = t8a; n = 4; }
	else if (id == 0x48) { t = t48; n = 2; }
	else if (id == 0x0a) { t = t0a; n = 4; }
	if (!t) {
		printf("id not one U-Boot knows: nothing sent (U-Boot sends nothing either)\n");
	} else if (!do_init) {
		printf("id known; 'init' would send %d words\n", n);
	} else {
		for (int i = 0; i < n; i++) {
			write16(t[i]);
			printf("sent 0x%04x\n", t[i]);
		}
	}
	printf("GPIO3 after: data 0x%08x direction 0x%08x input 0x%08x\n", g[DR / 4], g[DDR / 4], g[EXT / 4]);
	return 0;
}
