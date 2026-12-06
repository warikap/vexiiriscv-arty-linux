/*
 * S-mode test payload for OpenSBI (generic platform) on VexiiRiscv Arty.
 *
 * Prints through SBI (DBCN, falling back to the legacy console_putchar):
 *   - SBI spec/implementation version, machine IDs, extension probes;
 *   - the FDT passed in a1 (magic, size, /chosen, cpu@0, PLIC contexts,
 *     /reserved-memory with the OpenSBI M-mode regions);
 *   - misaligned load/store emulation by OpenSBI;
 *   - IPI to self (CLINT MSIP -> M-mode -> SSIP), remote fence.i;
 *   - timer: sbi_set_timer(rdtime + TIMER_TICKS), STIP in S-mode,
 *     measured delay (TIMER_N rounds, the last one waits with wfi);
 *   - at the end SRST_TYPE (Makefile PAYLOAD_SRST): 0 shutdown, 1 cold
 *     reboot, -1 none; then a wfi loop. This board has a reboot device
 *     (syscon-reboot) but no shutdown device, so "shutdown" returns.
 *
 * The result line is "PAYLOAD RESULT: PASS" or "PAYLOAD RESULT: FAIL (<n>)",
 * followed by the SRST lines.
 */
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>

#include "sbi.h"

#ifndef TIMEBASE_HZ
#define TIMEBASE_HZ	81250000u
#endif
#ifndef TIMER_TICKS
#define TIMER_TICKS	812500u		/* 10 ms at 81.25 MHz */
#endif
#ifndef TIMER_N
#define TIMER_N		4
#endif
#ifndef FW_TEXT_START
#define FW_TEXT_START	0x80000000u
#endif
#ifndef FDT_ADDR
#define FDT_ADDR	0x82200000u
#endif

#define SSTATUS_SIE	(1u << 1)
#define SIE_SSIE	(1u << 1)
#define SIE_STIE	(1u << 5)
#define SIP_SSIP	(1u << 1)
#define SCAUSE_IRQ	0x80000000u
#define IRQ_S_SOFT	1
#define IRQ_S_TIMER	5

#define csr_read(csr) ({ unsigned long __v; \
	asm volatile("csrr %0, " #csr : "=r"(__v) :: "memory"); __v; })
#define csr_set(csr, val) \
	asm volatile("csrs " #csr ", %0" :: "rK"(val) : "memory")
#define csr_clear(csr, val) \
	asm volatile("csrc " #csr ", %0" :: "rK"(val) : "memory")

extern char _start[], _payload_end[];

static unsigned fails;

/* ------------------------------------------------------------------ */
/* Freestanding helpers (the compiler may emit calls to these)         */
/* ------------------------------------------------------------------ */
void *memset(void *d, int c, size_t n)
{
	unsigned char *p = d;

	while (n--)
		*p++ = (unsigned char)c;
	return d;
}

void *memcpy(void *d, const void *s, size_t n)
{
	unsigned char *dp = d;
	const unsigned char *sp = s;

	while (n--)
		*dp++ = *sp++;
	return d;
}

static size_t str_len(const char *s)
{
	size_t n = 0;

	while (s[n])
		n++;
	return n;
}

static int str_eq(const char *a, const char *b)
{
	while (*a && *a == *b) {
		a++;
		b++;
	}
	return *a == *b;
}

static int str_starts(const char *s, const char *prefix)
{
	while (*prefix)
		if (*s++ != *prefix++)
			return 0;
	return 1;
}

/* ------------------------------------------------------------------ */
/* Console                                                             */
/* ------------------------------------------------------------------ */
static int have_dbcn, have_time;
static char line[128];
static unsigned line_len;

static void con_flush(void)
{
	unsigned off = 0;

	if (have_dbcn) {
		while (off < line_len) {
			struct sbiret r = sbi_call(SBI_EXT_DBCN, 0,
						   line_len - off,
						   (unsigned long)(line + off),
						   0, 0);
			if (r.error || r.value <= 0) {
				have_dbcn = 0;	/* fall back to legacy */
				break;
			}
			off += (unsigned)r.value;
		}
	}
	for (; off < line_len; off++)
		sbi_legacy_call(SBI_EXT_LEGACY_PUTCHAR,
				(unsigned char)line[off], 0);
	line_len = 0;
}

static void con_putc(char c)
{
	if (c == '\n')
		con_putc('\r');
	line[line_len++] = c;
	if (c == '\n' || line_len == sizeof(line))
		con_flush();
}

static void con_puts(const char *s)
{
	while (*s)
		con_putc(*s++);
}

static void put_num(unsigned long v, unsigned base, int width, char pad)
{
	char buf[12];
	int n = 0;

	do {
		unsigned d = v % base;
		buf[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
		v /= base;
	} while (v);
	while (width-- > n)
		con_putc(pad);
	while (n)
		con_putc(buf[--n]);
}

/* %s %c %d %u %x %p, optional '0' flag and width, 'l' accepted */
static void pr(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	for (; *fmt; fmt++) {
		char pad = ' ';
		int width = 0;

		if (*fmt != '%') {
			con_putc(*fmt);
			continue;
		}
		fmt++;
		if (*fmt == '0') {
			pad = '0';
			fmt++;
		}
		while (*fmt >= '0' && *fmt <= '9')
			width = width * 10 + (*fmt++ - '0');
		while (*fmt == 'l')
			fmt++;
		switch (*fmt) {
		case 's':
			con_puts(va_arg(ap, const char *));
			break;
		case 'c':
			con_putc((char)va_arg(ap, int));
			break;
		case 'd': {
			long v = va_arg(ap, long);
			if (v < 0) {
				con_putc('-');
				v = -v;
			}
			put_num((unsigned long)v, 10, width, pad);
			break;
		}
		case 'u':
			put_num(va_arg(ap, unsigned long), 10, width, pad);
			break;
		case 'x':
			put_num(va_arg(ap, unsigned long), 16, width, pad);
			break;
		case 'p':
			con_puts("0x");
			put_num(va_arg(ap, unsigned long), 16, 8, '0');
			break;
		case '%':
			con_putc('%');
			break;
		default:
			con_putc('?');
			break;
		}
	}
	va_end(ap);
}

static void check(int ok, const char *what)
{
	pr("  [%s] %s\n", ok ? "PASS" : "FAIL", what);
	if (!ok)
		fails++;
}

/* ------------------------------------------------------------------ */
/* Time                                                                */
/* ------------------------------------------------------------------ */
static uint64_t rdtime64(void)
{
	uint32_t hi, lo, hi2;

	do {
		asm volatile("rdtimeh %0" : "=r"(hi));
		asm volatile("rdtime %0" : "=r"(lo));
		asm volatile("rdtimeh %0" : "=r"(hi2));
	} while (hi != hi2);
	return ((uint64_t)hi << 32) | lo;
}

static void set_timer(uint64_t t)
{
	if (have_time)
		sbi_call(SBI_EXT_TIME, 0, (uint32_t)t, (uint32_t)(t >> 32), 0, 0);
	else
		sbi_legacy_call(SBI_EXT_LEGACY_SET_TIMER, (uint32_t)t,
				(uint32_t)(t >> 32));
}

/* ticks -> microseconds, exact for TIMEBASE_HZ = 81.25 MHz (x4/325) */
static uint32_t ticks_to_us(uint32_t t)
{
	if (TIMEBASE_HZ == 81250000u && t < 0x40000000u)
		return t * 4u / 325u;
	return t / (TIMEBASE_HZ / 1000000u);
}

/* ------------------------------------------------------------------ */
/* Traps                                                               */
/* ------------------------------------------------------------------ */
static volatile uint64_t t_irq;
static volatile unsigned timer_irqs, ssip_irqs;

void trap_handler(unsigned long scause, unsigned long sepc,
		  unsigned long stval)
{
	if (scause == (SCAUSE_IRQ | IRQ_S_TIMER)) {
		t_irq = rdtime64();
		csr_clear(sie, SIE_STIE);
		set_timer(~0ull);	/* clears STIP */
		timer_irqs++;
		return;
	}
	if (scause == (SCAUSE_IRQ | IRQ_S_SOFT)) {
		csr_clear(sip, SIP_SSIP);
		ssip_irqs++;
		return;
	}

	if (line_len)
		con_putc('\n');
	pr("\nUNEXPECTED S-MODE TRAP scause=%p sepc=%p stval=%p\n",
	   scause, sepc, stval);
	pr("PAYLOAD RESULT: FAIL (trap)\n");
	for (;;)
		asm volatile("wfi");
}

/* ------------------------------------------------------------------ */
/* SBI information                                                     */
/* ------------------------------------------------------------------ */
static long probe(unsigned long ext)
{
	struct sbiret r = sbi_call(SBI_EXT_BASE, SBI_BASE_PROBE_EXT, ext,
				   0, 0, 0);
	return r.error ? 0 : r.value;
}

static const struct {
	const char *name;
	unsigned long id;
} exts[] = {
	{ "BASE", SBI_EXT_BASE },
	{ "TIME", SBI_EXT_TIME },
	{ "IPI",  SBI_EXT_IPI },
	{ "RFNC", SBI_EXT_RFNC },
	{ "HSM",  SBI_EXT_HSM },
	{ "SRST", SBI_EXT_SRST },
	{ "PMU",  SBI_EXT_PMU },
	{ "DBCN", SBI_EXT_DBCN },
	{ "SUSP", SBI_EXT_SUSP },
	{ "legacy console_putchar", SBI_EXT_LEGACY_PUTCHAR },
};

static void sbi_info(void)
{
	struct sbiret spec = sbi_call(SBI_EXT_BASE, SBI_BASE_GET_SPEC_VERSION,
				      0, 0, 0, 0);
	struct sbiret id = sbi_call(SBI_EXT_BASE, SBI_BASE_GET_IMPL_ID,
				    0, 0, 0, 0);
	struct sbiret ver = sbi_call(SBI_EXT_BASE, SBI_BASE_GET_IMPL_VERSION,
				     0, 0, 0, 0);
	unsigned i;

	pr("SBI spec version: %u.%u\n",
	   ((unsigned long)spec.value >> 24) & 0x7f,
	   (unsigned long)spec.value & 0xffffff);
	pr("SBI impl id: %u (%s), impl version: 0x%x (%u.%u)\n",
	   id.value, id.value == 1 ? "OpenSBI" : "?", ver.value,
	   (unsigned long)ver.value >> 16, (unsigned long)ver.value & 0xffff);
	pr("mvendorid=0x%x marchid=0x%x mimpid=0x%x\n",
	   sbi_call(SBI_EXT_BASE, SBI_BASE_GET_MVENDORID, 0, 0, 0, 0).value,
	   sbi_call(SBI_EXT_BASE, SBI_BASE_GET_MARCHID, 0, 0, 0, 0).value,
	   sbi_call(SBI_EXT_BASE, SBI_BASE_GET_MIMPID, 0, 0, 0, 0).value);
	pr("SBI extensions:\n");
	for (i = 0; i < sizeof(exts) / sizeof(exts[0]); i++)
		pr("  %s: %s\n", exts[i].name,
		   probe(exts[i].id) ? "yes" : "no");

	check(!spec.error && ((unsigned long)spec.value >> 24) >= 2,
	      "SBI spec version >= 2.0");
	check(id.value == 1, "implementation is OpenSBI");
	check(have_time, "TIME extension present");
	check(probe(SBI_EXT_IPI) && probe(SBI_EXT_RFNC) && probe(SBI_EXT_HSM),
	      "IPI, RFNC and HSM present");
	check(have_dbcn, "DBCN present (console output uses it)");
}

/* ------------------------------------------------------------------ */
/* FDT                                                                 */
/* ------------------------------------------------------------------ */
#define FDT_MAGIC	0xd00dfeedu
#define FDT_BEGIN_NODE	1
#define FDT_END_NODE	2
#define FDT_PROP	3
#define FDT_NOP		4
#define FDT_END		9

#define MAX_RESV	8

static uint32_t be32(const void *p)
{
	const uint8_t *b = p;

	return ((uint32_t)b[0] << 24) | ((uint32_t)b[1] << 16) |
	       ((uint32_t)b[2] << 8) | b[3];
}

static struct {
	char name[32];
	uint32_t base, size;
	int nomap, has_reg;
} resv[MAX_RESV];
static int nresv, have_resv_node, cpu0_okay = 1;
static uint32_t root_ac = 2, root_sc = 1;

static void fdt_prop(const char *path, const char *name,
		     const uint8_t *val, uint32_t len)
{
	uint32_t i;

	if (str_eq(path, "")) {
		if (str_eq(name, "#address-cells") && len == 4)
			root_ac = be32(val);
		else if (str_eq(name, "#size-cells") && len == 4)
			root_sc = be32(val);
		else if (str_eq(name, "model"))
			pr("  model: %s\n", (const char *)val);
	} else if (str_eq(path, "/chosen")) {
		if (str_eq(name, "bootargs") || str_eq(name, "stdout-path"))
			pr("  /chosen %s: \"%s\"\n", name, (const char *)val);
	} else if (str_eq(path, "/cpus/cpu@0")) {
		if (str_eq(name, "riscv,isa"))
			pr("  cpu@0 riscv,isa: \"%s\"\n", (const char *)val);
		else if (str_eq(name, "status")) {
			pr("  cpu@0 status: \"%s\"\n", (const char *)val);
			cpu0_okay = str_eq((const char *)val, "okay");
		}
	} else if (str_starts(path, "/soc/interrupt-controller@f0c00000") &&
		   str_eq(name, "interrupts-extended")) {
		pr("  PLIC interrupts-extended:");
		for (i = 0; i + 4 <= len; i += 4)
			pr(" 0x%x", be32(val + i));
		pr("\n");
	} else if (str_starts(path, "/reserved-memory/") && nresv > 0) {
		int r = nresv - 1;

		if (str_eq(name, "no-map"))
			resv[r].nomap = 1;
		else if (str_eq(name, "reg") &&
			 len == 4 * (root_ac + root_sc)) {
			/* 32-bit platform: low cells only */
			resv[r].base = be32(val + 4 * (root_ac - 1));
			resv[r].size = be32(val + 4 * (root_ac + root_sc - 1));
			resv[r].has_reg = 1;
		}
	}
}

static int fdt_walk(const uint8_t *fdt)
{
	const uint8_t *p = fdt + be32(fdt + 8);		/* off_dt_struct */
	const char *strs = (const char *)fdt + be32(fdt + 12);
	const uint8_t *end = p + be32(fdt + 36);	/* size_dt_struct */
	char path[160];
	unsigned plen[16];
	int depth = 0;

	path[0] = 0;
	while (p < end) {
		uint32_t tok = be32(p);

		p += 4;
		if (tok == FDT_BEGIN_NODE) {
			const char *name = (const char *)p;
			size_t n = str_len(name), l = str_len(path);

			if (depth >= 16)
				return -1;
			plen[depth++] = (unsigned)l;
			if (depth > 1 && l + n + 2 < sizeof(path)) {
				path[l] = '/';
				memcpy(path + l + 1, name, n + 1);
			}
			if (str_eq(path, "/reserved-memory"))
				have_resv_node = 1;
			if (depth == 3 && str_starts(path, "/reserved-memory/") &&
			    nresv < MAX_RESV) {
				size_t k;

				for (k = 0; k < n && k < sizeof(resv[0].name) - 1; k++)
					resv[nresv].name[k] = name[k];
				resv[nresv].name[k] = 0;
				nresv++;
			}
			p += (n + 1 + 3) & ~3u;
		} else if (tok == FDT_END_NODE) {
			if (depth == 0)
				return -1;
			path[plen[--depth]] = 0;
		} else if (tok == FDT_PROP) {
			uint32_t len = be32(p);

			fdt_prop(path, strs + be32(p + 4), p + 8, len);
			p += 8 + ((len + 3) & ~3u);
		} else if (tok == FDT_NOP) {
			continue;
		} else if (tok == FDT_END) {
			return 0;
		} else {
			return -1;
		}
	}
	return -1;
}

static void fdt_test(unsigned long fdt_addr)
{
	const uint8_t *fdt = (const uint8_t *)fdt_addr;
	uint32_t payload_base = (uint32_t)(unsigned long)_start;
	uint32_t cover_end = FW_TEXT_START;
	int i, changed, overlap = 0;

	pr("FDT at %p (expected %p)\n", fdt_addr, (unsigned long)FDT_ADDR);
	check(fdt_addr == FDT_ADDR, "a1 = FW_PAYLOAD_FDT_ADDR");
	check(fdt_addr >= (unsigned long)_payload_end,
	      "FDT lies above the payload (incl. .bss and stack)");
	if (!fdt_addr || (fdt_addr & 3)) {
		check(0, "FDT address usable");
		return;
	}
	pr("  magic 0x%08x, totalsize %u, version %u\n", be32(fdt),
	   be32(fdt + 4), be32(fdt + 20));
	check(be32(fdt) == FDT_MAGIC, "FDT magic 0xd00dfeed");
	if (be32(fdt) != FDT_MAGIC)
		return;

	check(fdt_walk(fdt) == 0, "FDT structure walk");
	check(cpu0_okay, "cpu@0 not disabled by OpenSBI");

	pr("  /reserved-memory: %s, %d child node(s)\n",
	   have_resv_node ? "present" : "absent", nresv);
	for (i = 0; i < nresv; i++) {
		pr("    %s: %p..%p%s\n", resv[i].name,
		   (unsigned long)resv[i].base,
		   (unsigned long)(resv[i].base + resv[i].size - 1),
		   resv[i].nomap ? " no-map" : "");
		if (resv[i].has_reg && resv[i].base < payload_base + 0x400000u &&
		    resv[i].base + resv[i].size > payload_base)
			overlap = 1;
	}

	/* Union of no-map regions contiguous from FW_TEXT_START */
	do {
		changed = 0;
		for (i = 0; i < nresv; i++) {
			if (resv[i].has_reg && resv[i].nomap &&
			    resv[i].base <= cover_end &&
			    resv[i].base + resv[i].size > cover_end) {
				cover_end = resv[i].base + resv[i].size;
				changed = 1;
			}
		}
	} while (changed);
	pr("  no-map coverage from %p: %u KiB (up to %p)\n",
	   (unsigned long)FW_TEXT_START,
	   (unsigned long)((cover_end - FW_TEXT_START) >> 10),
	   (unsigned long)cover_end);
	check(cover_end > FW_TEXT_START,
	      "OpenSBI region at FW_TEXT_START reserved (no-map)");
	check(!overlap && cover_end <= payload_base,
	      "reserved regions end below the payload / kernel base");
}

/* ------------------------------------------------------------------ */
/* Misaligned access emulation (Vexii traps, OpenSBI emulates in M)    */
/* ------------------------------------------------------------------ */
static void misaligned_test(void)
{
	static volatile uint8_t buf[16] __attribute__((aligned(4)));
	uint32_t w, h;
	unsigned i;

	pr("Misaligned access emulation:\n");
	for (i = 0; i < sizeof(buf); i++)
		buf[i] = (uint8_t)(i + 1);

	asm volatile("lw %0, 1(%1)" : "=r"(w) : "r"(buf) : "memory");
	asm volatile("lhu %0, 3(%1)" : "=r"(h) : "r"(buf) : "memory");
	pr("  lw @+1 = 0x%08x, lhu @+3 = 0x%04x\n", w, h);
	check(w == 0x05040302u && h == 0x0504u, "misaligned loads");

	asm volatile("sw %0, 9(%1)" :: "r"(0xa1b2c3d4u), "r"(buf) : "memory");
	check(buf[8] == 9 && buf[9] == 0xd4 && buf[10] == 0xc3 &&
	      buf[11] == 0xb2 && buf[12] == 0xa1 && buf[13] == 14,
	      "misaligned store");
}

/* ------------------------------------------------------------------ */
/* IPI to self, remote fence.i, HSM status                             */
/* ------------------------------------------------------------------ */
static void ipi_test(unsigned long hartid)
{
	struct sbiret r;
	uint64_t t0;

	pr("IPI / RFENCE / HSM (hart %u):\n", hartid);
	r = sbi_call(SBI_EXT_HSM, 2, hartid, 0, 0, 0);
	pr("  hart_get_status = %d (err %d)\n", r.value, r.error);
	check(!r.error && r.value == 0, "HSM: hart STARTED");

	csr_set(sie, SIE_SSIE);
	csr_set(sstatus, SSTATUS_SIE);
	r = sbi_call(SBI_EXT_IPI, 0, 1ul << hartid, 0, 0, 0);
	t0 = rdtime64();
	while (!ssip_irqs && rdtime64() - t0 < TIMEBASE_HZ / 100)
		;
	csr_clear(sstatus, SSTATUS_SIE);
	csr_clear(sie, SIE_SSIE);
	pr("  send_ipi(self) err %d, SSIP interrupts %u\n", r.error,
	   ssip_irqs);
	check(!r.error && ssip_irqs == 1, "IPI to self delivered as SSIP");

	r = sbi_call(SBI_EXT_RFNC, 0, 1ul << hartid, 0, 0, 0);
	check(!r.error, "remote_fence_i(self)");
	r = sbi_call(SBI_EXT_RFNC, 1, 1ul << hartid, 0, 0, 0);
	check(!r.error, "remote_sfence_vma(self, all)");
}

/* ------------------------------------------------------------------ */
/* Timer                                                               */
/* ------------------------------------------------------------------ */
static void timer_test(void)
{
	/* 10 % + 100 us for the M -> OpenSBI -> S trap path (cold caches) */
	const uint32_t margin = TIMER_TICKS / 10 + TIMEBASE_HZ / 10000;
	int i;

	pr("Timer: %u rounds, %u ticks (%u us) each, timebase %u Hz\n",
	   (unsigned long)TIMER_N, (unsigned long)TIMER_TICKS,
	   (unsigned long)ticks_to_us(TIMER_TICKS),
	   (unsigned long)TIMEBASE_HZ);
	pr("  sip=0x%x before the test\n", csr_read(sip));

	for (i = 0; i < TIMER_N; i++) {
		int use_wfi = (i == TIMER_N - 1);
		unsigned before = timer_irqs;
		uint64_t t0 = rdtime64();
		uint32_t d;

		set_timer(t0 + TIMER_TICKS);
		csr_set(sie, SIE_STIE);
		if (use_wfi) {
			/*
			 * Race-free: wfi with SIE = 0 wakes on the pending
			 * STIP, the trap is taken when SIE is opened.
			 */
			while (timer_irqs == before) {
				asm volatile("wfi");
				csr_set(sstatus, SSTATUS_SIE);
				asm volatile("nop");
				csr_clear(sstatus, SSTATUS_SIE);
			}
		} else {
			csr_set(sstatus, SSTATUS_SIE);
			while (timer_irqs == before &&
			       rdtime64() - t0 < 4ull * TIMER_TICKS + 81250)
				;
			csr_clear(sstatus, SSTATUS_SIE);
		}
		if (timer_irqs == before) {
			csr_clear(sie, SIE_STIE);
			pr("  round %d: no STIP within %u ticks\n", i,
			   (unsigned long)(4 * TIMER_TICKS + 81250));
			check(0, "timer interrupt");
			continue;
		}
		d = (uint32_t)(t_irq - t0);
		pr("  round %d%s: %u ticks = %u us (latency %d ticks)\n", i,
		   use_wfi ? " (wfi)" : "", (unsigned long)d,
		   (unsigned long)ticks_to_us(d), (long)(d - TIMER_TICKS));
		check(d >= TIMER_TICKS && d < TIMER_TICKS + margin,
		      "STIP after the programmed delay");
	}
	check(!(csr_read(sip) & (1u << IRQ_S_TIMER)),
	      "STIP clear after sbi_set_timer(-1)");
}

/* ------------------------------------------------------------------ */
void payload_main(unsigned long hartid, unsigned long fdt)
{
	/* Probe the console extension first (without printing) */
	have_dbcn = probe(SBI_EXT_DBCN) != 0;
	have_time = probe(SBI_EXT_TIME) != 0;

	pr("\n=== VexiiRiscv Arty S-mode SBI test payload ===\n");
	pr("hart %u, a1 (FDT) = %p, payload %p..%p, console via %s\n",
	   hartid, fdt, (unsigned long)_start, (unsigned long)_payload_end,
	   have_dbcn ? "DBCN" : "legacy console_putchar");

	sbi_info();
	fdt_test(fdt);
	misaligned_test();
	ipi_test(hartid);
	timer_test();

	if (fails)
		pr("PAYLOAD RESULT: FAIL (%u)\n", fails);
	else
		pr("PAYLOAD RESULT: PASS\n");

	if (SRST_TYPE < 0) {
		pr("SRST not requested: done, wfi loop\n");
	} else if (probe(SBI_EXT_SRST)) {
		struct sbiret r;

		pr("SRST: system_reset(%s)\n",
		   SRST_TYPE == SBI_SRST_TYPE_COLD_REBOOT ? "cold reboot" :
							     "shutdown");
		r = sbi_call(SBI_EXT_SRST, 0, SRST_TYPE,
			     SBI_SRST_REASON_NONE, 0, 0);
		pr("SRST returned, error %d\n", r.error);
	} else {
		pr("SRST not available: done, wfi loop\n");
	}
	for (;;)
		asm volatile("wfi");
}
