/*
 * u3lcd: initialise the HY300 TXCZ board's LCD panel controller from Linux userland, exactly as its
 * own Android kernel does it. Nothing here touches storage.
 *
 *   u3lcd show     print the pins and the sequence (no pin is changed)
 *   u3lcd init     the vendor sequence: controller reset, 26 setting blocks, 2 extra blocks
 *   u3lcd on       one more block, 0x29 ("display on"): the vendor table has it, its code never sends it
 *
 * Decoded from the board's vendor kernel (Linux 4.19.232, built by txcz 26 Aug 2025; symbols
 * from vmlinux-to-elf): TXCZ added the whole thing inline to panel_simple_probe (ffffff80086b9c38),
 * after drm_panel_add, unconditionally. The vendor tree names the three serial pins spi-sdi/scl/cs
 * but has no rockchip,cmd-type, so Rockchip's own SPI code never runs; the probe code drives them
 * with gpio_request + gpiod_direction_output_raw, by number:
 *   65 GPIO2_A1 led_cs   66 GPIO2_A2 led_cl   67 GPIO2_A3 led_da
 *   111 GPIO3_B7 led_stb 117 GPIO3_C5 led_rst (11 GPIO0_B3 fan, 107 GPIO3_B3 Lcd_power: not ours)
 * ("led_" is TXCZ's naming; the data are LCD controller commands: 0x11 sleep out, 0x36, gamma 0xc8 ...)
 * The vendor order, with its delays (__const_udelay / msleep arguments):
 *   stb=1, cs=1; rst=0, 100 ms; rst=1, 100 ms; stb=0;
 *   block r = 0..25 (bytes rows[r][0..row_len[r]-1]), 200 ms extra after block 24:
 *     cs=0, 10 us; per byte, 8 bits MSB first: 1 us, da=bit, cl=0, 2 us, cl=1;
 *     10 us, cs=1, da=1, cl=1
 *   stb=1 (fan=1), stb=0; groups g = 0,1 (grp[g][0..4]): cl=0, cs=0, 10 us, bytes as above,
 *     10 us, cs=1, da=1, cl=1;
 *   da=0, cl=0, 100 ms, stb=1; (fan=1, 1.5 s, Lcd_power=1: the lamp, left to the caller).
 * End state matches Android's recovery (per /sys/kernel/debug/gpio): cs hi, cl lo, da lo,
 * stb hi, rst hi.
 *
 * Pins through /dev/mem: GPIO2 0xff260000 bits 1-3, GPIO3 0xff270000 bits 15 and 21 (data 0x00,
 * direction 0x04), read-modify-write of those bits only. GPIO3_B7 is the tree's power-enable hog
 * (left high by the kernel); this tool drops it low for the blocks as the vendor does and leaves it
 * high. The pin mux (GPIO function) comes from the tree (lcd_ctl_pins on the panel node).
 * Refuses on anything but the TXCZ tree (compatible hy300,txcz-unit3): the Q2707 board's GPIO3 bits differ.
 */
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

/* Generated from the TXCZ board's vendor kernel (vmlinux-to-elf of boot.img, Linux 4.19.232 txcz),
 * LCD_REG_DEF @ffffff80093e42d8 sha256(27 rows x 84 bytes) = a210b001042629cd8b13c4f5fe6db899a9d762b47e5c5c2a667ba597441b98e0
 * LCD_Cont @ffffff80093e4bb8, LCD_REG_DEF_265 @ffffff80093e4bf0. Rows 0-25 are sent; row 26 (0x29,
 * display on) is in the table but the vendor code never sends it. */
#define NROWS 27
static const unsigned char row_len[NROWS] = {7, 5, 6, 6, 10, 11, 6, 18, 11, 11, 27, 27, 27, 27, 31, 9, 10, 42, 5, 5, 5, 5, 5, 4, 5, 4, 4};
static const unsigned char rows[NROWS][42] = {
	{0xf1, 0x01, 0x03, 0xdf, 0x91, 0x68, 0xf9},
	{0xf1, 0x01, 0x01, 0xde, 0x00},
	{0xf1, 0x01, 0x02, 0xb2, 0x00, 0xb1},
	{0xf1, 0x01, 0x02, 0xb3, 0x00, 0x7d},
	{0xf1, 0x01, 0x06, 0xc1, 0x00, 0x50, 0x00, 0x00, 0x00, 0x00},
	{0xf1, 0x01, 0x07, 0xbb, 0x00, 0x15, 0x04, 0x23, 0x1c, 0x44, 0x44},
	{0xf1, 0x01, 0x02, 0xbe, 0x1a, 0xf2},
	{0xf1, 0x01, 0x0e, 0xc3, 0x10, 0x23, 0x78, 0x23, 0x78, 0x05, 0x05, 0x05, 0x05, 0x15, 0x15, 0x31, 0x85, 0x1c},
	{0xf1, 0x01, 0x07, 0xc4, 0x13, 0x2c, 0x00, 0x1b, 0x0a, 0x08, 0x14},
	{0xf1, 0x01, 0x07, 0xcf, 0x00, 0x00, 0x8d, 0x01, 0x7c, 0x00, 0x8d},
	{0xf1, 0x01, 0x17, 0xd0, 0x00, 0x04, 0x04, 0x06, 0x06, 0x08, 0x08, 0x0a, 0x0a, 0x00, 0x00, 0x02, 0x02, 0x1e, 0x1e, 0x1f, 0x1f, 0x1f, 0x1f, 0x1f, 0x1f, 0x20, 0x20},
	{0xf1, 0x01, 0x17, 0xd1, 0x00, 0x05, 0x05, 0x07, 0x07, 0x09, 0x09, 0x0b, 0x0b, 0x01, 0x01, 0x03, 0x03, 0x1e, 0x1e, 0x1f, 0x1f, 0x1f, 0x1f, 0x1f, 0x1f, 0x21, 0x21},
	{0xf1, 0x01, 0x17, 0xd2, 0x00, 0x0b, 0x0b, 0x09, 0x09, 0x07, 0x07, 0x05, 0x05, 0x03, 0x03, 0x01, 0x01, 0x1f, 0x1f, 0x1e, 0x1e, 0x1f, 0x1f, 0x1f, 0x1f, 0x21, 0x21},
	{0xf1, 0x01, 0x17, 0xd3, 0x00, 0x0a, 0x0a, 0x08, 0x08, 0x06, 0x06, 0x04, 0x04, 0x02, 0x02, 0x00, 0x00, 0x1f, 0x1f, 0x1e, 0x1e, 0x1f, 0x1f, 0x1f, 0x1f, 0x20, 0x20},
	{0xf1, 0x01, 0x1b, 0xd4, 0x30, 0x00, 0x00, 0x08, 0x00, 0x0a, 0x00, 0x04, 0xc2, 0x00, 0x00, 0x03, 0x03, 0x00, 0x00, 0x80, 0x06, 0xc0, 0x08, 0x03, 0x03, 0x10, 0x80, 0x02, 0x40, 0x00, 0x03},
	{0xf1, 0x01, 0x05, 0xd5, 0x68, 0x73, 0x00, 0x0c, 0x08},
	{0xf1, 0x01, 0x06, 0xb7, 0x10, 0x1f, 0x01, 0x10, 0x1f, 0x01},
	{0xf1, 0x01, 0x26, 0xc8, 0x7f, 0x4f, 0x38, 0x28, 0x21, 0x11, 0x15, 0x00, 0x1a, 0x1a, 0x1c, 0x3b, 0x2a, 0x34, 0x27, 0x24, 0x15, 0x0e, 0x08, 0x7f, 0x4f, 0x38, 0x28, 0x21, 0x11, 0x15, 0x00, 0x1a, 0x1a, 0x1c, 0x3b, 0x2a, 0x34, 0x27, 0x24, 0x15, 0x0e, 0x08},
	{0xf1, 0x01, 0x01, 0xde, 0x02},
	{0xf1, 0x01, 0x01, 0xc1, 0x15},
	{0xf1, 0x01, 0x01, 0xe7, 0x01},
	{0xf1, 0x01, 0x01, 0xde, 0x03},
	{0xf1, 0x01, 0x01, 0xc1, 0x74},
	{0xf1, 0x01, 0x00, 0xde},
	{0xf1, 0x01, 0x01, 0x36, 0x03},
	{0xf1, 0x01, 0x00, 0x11},
	{0xf1, 0x01, 0x00, 0x29},
};
static const unsigned char grp[2][5] = {{0xf1, 0x4c, 0x01, 0xee, 0x00}, {0xf1, 0x4c, 0x01, 0x36, 0x03}};

#define GPIO2_BASE 0xff260000UL
#define GPIO3_BASE 0xff270000UL
#define DR 0x00
#define DDR 0x04
#define CS (1u << 1)	/* GPIO2_A1 */
#define CL (1u << 2)	/* GPIO2_A2 */
#define DA (1u << 3)	/* GPIO2_A3 */
#define STB (1u << 15)	/* GPIO3_B7 */
#define RST (1u << 21)	/* GPIO3_C5 */
#define MINE2 (CS | CL | DA)
#define MINE3 (STB | RST)

static volatile uint32_t *g2, *g3;

static void udelay(long us)
{
	struct timespec t0, t;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	do
		clock_gettime(CLOCK_MONOTONIC, &t);
	while ((t.tv_sec - t0.tv_sec) * 1000000L + (t.tv_nsec - t0.tv_nsec) / 1000 < us);
}

static void mdelay(long ms) { usleep(ms * 1000); }

static void set(volatile uint32_t *g, uint32_t bit, int high)
{
	uint32_t v = g[DR / 4];
	g[DR / 4] = high ? (v | bit) : (v & ~bit);
}

static void sendbyte(unsigned b)
{
	for (int i = 0; i < 8; i++, b <<= 1) {
		udelay(1);
		set(g2, DA, b & 0x80);
		set(g2, CL, 0);
		udelay(2);
		set(g2, CL, 1);
	}
}

static void block(const unsigned char *p, int n, int cl_low_first)
{
	if (cl_low_first)
		set(g2, CL, 0);
	set(g2, CS, 0);
	udelay(10);
	for (int i = 0; i < n; i++)
		sendbyte(p[i]);
	udelay(10);
	set(g2, CS, 1);
	set(g2, DA, 1);
	set(g2, CL, 1);
}

/* the tables must look like the vendor's: f1 01 N cmd + N parameters (f1 4c 01 .. for grp) */
static int tables_ok(void)
{
	for (int r = 0; r < NROWS; r++)
		if (rows[r][0] != 0xf1 || rows[r][1] != 0x01 || row_len[r] != 4 + rows[r][2] || row_len[r] > 42)
			return 0;
	for (int i = 0; i < 2; i++)
		if (grp[i][0] != 0xf1 || grp[i][1] != 0x4c || grp[i][2] != 0x01)
			return 0;
	return rows[25][3] == 0x11 && rows[26][3] == 0x29 && rows[24][3] == 0x36;
}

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

static void state(const char *when)
{
	printf("%s: GPIO2 data %08x dir %08x (cs %d cl %d da %d)  GPIO3 data %08x dir %08x (stb %d rst %d)\n",
	       when, g2[DR / 4], g2[DDR / 4], !!(g2[DR / 4] & CS), !!(g2[DR / 4] & CL), !!(g2[DR / 4] & DA),
	       g3[DR / 4], g3[DDR / 4], !!(g3[DR / 4] & STB), !!(g3[DR / 4] & RST));
}

int main(int argc, char **argv)
{
	const char *cmd = argc == 2 ? argv[1] : "";
	if (strcmp(cmd, "show") && strcmp(cmd, "init") && strcmp(cmd, "on")) {
		fprintf(stderr, "usage: u3lcd show|init|on\n");
		return 2;
	}
	if (!tables_ok()) {
		printf("STOP: built-in tables fail their own format check\n");
		return 3;
	}
	if (!strcmp(cmd, "show")) {
		for (int r = 0; r < NROWS; r++) {
			printf("block %2d%s:", r, r == 26 ? " (u3lcd on only)" : "");
			for (int i = 0; i < row_len[r]; i++)
				printf(" %02x", rows[r][i]);
			printf("\n");
		}
		for (int i = 0; i < 2; i++)
			printf("extra %d: %02x %02x %02x %02x %02x\n", i, grp[i][0], grp[i][1], grp[i][2], grp[i][3], grp[i][4]);
	}
	if (!is_unit3()) {
		printf("STOP: not unit 3's tree (no hy300,txcz-unit3 in /proc/device-tree/compatible): no pin touched\n");
		return 3;
	}
	int fd = open("/dev/mem", O_RDWR | O_SYNC);
	if (fd < 0) {
		perror("/dev/mem");
		return 4;
	}
	void *m2 = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, GPIO2_BASE);
	void *m3 = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, GPIO3_BASE);
	if (m2 == MAP_FAILED || m3 == MAP_FAILED) {
		perror("mmap");
		return 4;
	}
	g2 = m2;
	g3 = m3;
	state("before");
	if (!strcmp(cmd, "show"))
		return 0;
	/* idle levels first, then outputs (as the vendor's direction_output calls leave them) */
	if (!strcmp(cmd, "init")) {
		set(g3, STB, 1);
		set(g2, CS, 1);
		set(g2, CL, 1);
		set(g2, DA, 1);
		g3[DDR / 4] |= STB;
		g2[DDR / 4] |= MINE2;
		set(g3, RST, 0);
		g3[DDR / 4] |= RST;
		mdelay(100);
		set(g3, RST, 1);
		mdelay(100);
		set(g3, STB, 0);
		for (int r = 0; r <= 25; r++) {
			block(rows[r], row_len[r], 0);
			if (r == 24)
				mdelay(200);
		}
		set(g3, STB, 1);
		udelay(10);
		set(g3, STB, 0);
		for (int i = 0; i < 2; i++)
			block(grp[i], 5, 1);
		set(g2, DA, 0);
		set(g2, CL, 0);
		mdelay(100);
		set(g3, STB, 1);
		printf("sent: reset, blocks 0-25, extra 0-1 (as the vendor kernel)\n");
	} else {
		if ((g2[DDR / 4] & MINE2) != MINE2) {
			printf("STOP: the serial pins are not outputs: run u3lcd init first\n");
			return 5;
		}
		block(rows[26], row_len[26], 1);
		set(g2, DA, 0);
		set(g2, CL, 0);
		printf("sent: block 26 (0x29 display on)\n");
	}
	state("after");
	return 0;
}
