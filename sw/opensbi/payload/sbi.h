/* Minimal SBI calling interface for the S-mode test payload (RV32). */
#ifndef SBI_H
#define SBI_H

#include <stdint.h>

/* Extension IDs */
#define SBI_EXT_LEGACY_SET_TIMER	0x00
#define SBI_EXT_LEGACY_PUTCHAR		0x01
#define SBI_EXT_BASE			0x10
#define SBI_EXT_TIME			0x54494D45	/* "TIME" */
#define SBI_EXT_IPI			0x00735049	/* "sPI" */
#define SBI_EXT_RFNC			0x52464E43	/* "RFNC" */
#define SBI_EXT_HSM			0x0048534D	/* "HSM" */
#define SBI_EXT_SRST			0x53525354	/* "SRST" */
#define SBI_EXT_PMU			0x00504D55	/* "PMU" */
#define SBI_EXT_DBCN			0x4442434E	/* "DBCN" */
#define SBI_EXT_SUSP			0x53555350	/* "SUSP" */

/* BASE function IDs */
#define SBI_BASE_GET_SPEC_VERSION	0
#define SBI_BASE_GET_IMPL_ID		1
#define SBI_BASE_GET_IMPL_VERSION	2
#define SBI_BASE_PROBE_EXT		3
#define SBI_BASE_GET_MVENDORID		4
#define SBI_BASE_GET_MARCHID		5
#define SBI_BASE_GET_MIMPID		6

/* SRST */
#define SBI_SRST_TYPE_SHUTDOWN		0
#define SBI_SRST_TYPE_COLD_REBOOT	1
#define SBI_SRST_REASON_NONE		0

struct sbiret {
	long error;
	long value;
};

static inline struct sbiret sbi_call(unsigned long ext, unsigned long fid,
				     unsigned long arg0, unsigned long arg1,
				     unsigned long arg2, unsigned long arg3)
{
	register unsigned long a0 asm("a0") = arg0;
	register unsigned long a1 asm("a1") = arg1;
	register unsigned long a2 asm("a2") = arg2;
	register unsigned long a3 asm("a3") = arg3;
	register unsigned long a6 asm("a6") = fid;
	register unsigned long a7 asm("a7") = ext;

	asm volatile("ecall"
		     : "+r"(a0), "+r"(a1)
		     : "r"(a2), "r"(a3), "r"(a6), "r"(a7)
		     : "memory");
	return (struct sbiret){ (long)a0, (long)a1 };
}

/* SBI v0.1 legacy call: a0 is the only result */
static inline long sbi_legacy_call(unsigned long ext, unsigned long arg0,
				   unsigned long arg1)
{
	register unsigned long a0 asm("a0") = arg0;
	register unsigned long a1 asm("a1") = arg1;
	register unsigned long a7 asm("a7") = ext;

	asm volatile("ecall"
		     : "+r"(a0), "+r"(a1)
		     : "r"(a7)
		     : "memory");
	return (long)a0;
}

#endif
