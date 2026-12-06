// Verilator testbench for the VexiiRiscv IP wrapper vexii_axi
// (hw/ip/vexii/src/vexii_axi.v + rtl/VexiiArty.v + src/vexii_rams.v).
//
// C++ slave models stand in for the block design:
//   m_axi_periph (pBus, AXI4-Lite), like axi_crossbar (Lite) + slaves:
//     0x0000_0000  boot ROM 32 KB (axi_bram_ctrl + BRAM, writable), +rom=
//     0x9200_0000  AXI UART-Lite (PG142): RX 0x0, TX 0x4, STAT 0x8, CTRL 0xC;
//                  interrupt = one-cycle pulse, exactly as axi_uartlite_v2_0
//                  (enable & (rx_present rising | tx_empty rising)) -> irq[1]
//                  +uart16550: AXI UART16550 instead (regs at +0x1000, stride 4,
//                  level interrupt), see Uart16550
//     0x9300_0000  AXI Quad SPI (legacy, x1, FIFO 256) + 16 MB SPI NOR
//                  (tb/qspi_model.h); +qspi_absent -> DECERR
//     0x9400_0000  AXI GPIO dual: DATA1 0x0 / TRI1 0x4 = sw[3:0] (inputs),
//                  DATA2 0x8 / TRI2 0xC = 4 outputs: [2:0] led[3:1],
//                  [3] soft reset request (E10.1, see 'SoC reset' below)
//     0x9F00_0000  testbench control (simulation only, not in the SoC)
//     everything else: DECERR, RDATA 0xDEC0DE1C (axi_crossbar decerr slave)
//   m_axi_mem (mBus, AXI4, ID 4): MIG-like DDR model, 256 MB @ 0x8000_0000,
//     sparse pages filled with 0xCC; everything else DECERR.
//
// Testbench control (0x9F00_0000):
//   +0x00 W  finish, value = exit code (0 = PASS)
//   +0x04 W  character to the console (same stream as UART TX, no delay)
//   +0x08 R  testbench cycle counter (low 32 bits)
//   +0x0C W  log value (hex) on the TB log
//   +0x10 W  push a byte into the UART RX FIFO (as if received on the line)
//   +0x14 W  level of irq[31:2] (bits 31:2 of the value)
//   +0x18 R  number of UART interrupt pulses (UART-Lite) / rising edges (16550)
//   +0x1C W  one-cycle pulse on irq_edge[31:1] (bits 31:1 of the value), driven
//            in the cycle after the write; R: number of pulses driven so far
//   +0x20 W  level of irq_edge[31:1] (ORed with the pulses)
//   +0x24 W  scheduled pulse: delay in cycles from the write (1 cycle wide,
//            mask set by +0x28); R: cycle of the last scheduled pulse (low 32 bits)
//   +0x28 W  irq_edge mask of the scheduled pulse (default bit 3)
//
// Plusargs (bus models):
//   +jitter[=seed]       random READY stalls and response latencies on both buses
//   +m_aw_mode=0|1|2     mBus AWREADY: 0 independent of W; 1 only after at least
//                        one W beat of that burst was accepted (W before AW);
//                        2 only after the whole W burst (WLAST) was accepted
//   +p_aw_mode=0|1       pBus AWREADY: 0 independent; 1 only after the W beat
//   +m_w_needs_aw        mBus WREADY only while an AW is pending (crossbar-like)
//   +m_r_ooo             mBus read data of different IDs returned out of order
//   +mem_lat=<n>         mBus first-beat read / B latency base (default 12)
//   +io_lat=<n>          pBus R/B latency base (default 2)
// Plusargs (UART / host model, see RxFeeder):
//   +rx=<file> [+rx_proto] [+rx_after=<text>] [+rx_cycles=<n>] [+rx_send_rest]
//                        (+rx_proto default rx_after: the complete prompt line incl. CR LF)
//   +tx_cycles=<n>       fixed cycles per TX byte. Default for the UART16550: the
//                        character time of the programmed line settings,
//                        16 x divisor x bits (8N1, divisor 10 -> 1600 cycles =
//                        507812 bd at 81.25 MHz); until a divisor is programmed
//                        1600. UART-Lite default: 1760 (460800 bd)
//   +rx_cycles=<n>       fixed cycles per RX byte (default: like TX, i.e. the
//                        16550 character time; 0 = flow controlled)
//   +txlog=<file>        copy of the console stream, +quiet: no echo to stdout
//   +rx_oe_at=<frame>:<n> set the RX overrun flag after payload byte n of frame
//   +tx_end=<text>       at the first instruction fetch from DDR the UART TX must
//                        be idle and the console must end with <text> (\r \n)
//   +uart16550           AXI UART16550 model instead of UART-Lite
//   +rom_text_end=<a>    end of the ROM .text: pBus reads below it count as fetches
// Plusargs (other):
//   +rom=<file>          ROM image (.bin, or .mem with one hex word per line)
//   +sw=<n>              switches sw[3:0] (GPIO channel 1)
//   +qspi_img=<file> +qspi_off=<n> +qspi_absent +qspi_byte_cycles=<n>
//                        (default 32 = 8 bits x C_SCK_RATIO 4) +qspi_axi_cycles=<n>
//                        (extra AXI latency of the controller, default 8)
//   +qspi_bits=8|32      C_NUM_TRANSFER_BITS of the model (default 32)
//   +qspi_startup_lost=<n> SCK cycles swallowed by STARTUPE2 after power-up
//                        (default 0)
//   +expect=<text>       repeatable, ordered; PASS when all were seen
//   +fail_on=<text>      repeatable; FAIL as soon as the text is seen
//   +post_cycles=<n>     cycles simulated after the last expect (default 2000)
//   +max_cycles=<n>      timeout -> FAIL (default 50,000,000)
//   +check_mem=<addr>:<file>  compare DDR with <file> at the first instruction
//                        fetch from DDR (first mBus AR with ID +ifetch_id, default 0)
//   +trace=<file.fst>    FST waveform (+trace_start=<cycle>)
//   +bus_log=<n>         print the first n bus transactions
//   +ddr_load=<addr>:<file>  repeatable: preload a binary into the DDR model
//                        before reset (E4-VS: fw_payload.bin at 0x80000000)
// SoC reset (E10.3, model of arty_vexii.v E10.1): a rising edge of GPIO2_DATA
// bit 3 (0x9400_0008, mask 0x8) resets the whole SoC: after +srst_delay
// cycles (default 10 = 2-FF synchroniser + edge on the 25 MHz clock) aresetn
// is held low for +srst_hold cycles (default 2000, shortened: on the board
// 1.31 ms + MIG restart and calibration), then the CPU restarts from the reset
// vector (boot ROM). At the start of the reset every peripheral model is reset
// (GPIO registers 0, UART16550 registers and FIFOs, Quad SPI, outstanding pBus/
// mBus transactions dropped), the UART characters not yet sent are lost (as
// the TX gate holds the line high) and the DDR model is cleared (0xCC, the DDR3
// content is not guaranteed across the MIG reset) unless +srst_keep_ddr.
// Like the RTL, edges while a reset is pending or active are ignored.
//   +srst_delay=<n> +srst_hold=<n> +srst_keep_ddr
//   +srst_max=<n>        more than n SoC resets -> FAIL (default 4)
// Every GPIO2_DATA access is logged ("GPIO DATA2 read/write").
// Probe model only (build/model_soc_probe, -DVEXII_PROBE, tb/probe.vlt):
//   +trap_log=<file>     one line per trap / xret / MTOPI read (cycle, cause,
//                        privilege, PC); summary always on stderr
//   +probe_max=<n>       limit of detailed lines in the trap log (default 100000)
//   PLIC source 3 edge gateway monitor (E7.1b): state ip / waitCompletion /
//   pending of the rising edge gateway around every irq_edge[3] pulse, a check
//   that no pulse is lost, summary 'plic gw3:' on stderr (only with pulses)
//
// Protocol checks on the masters (always on): VALID held until READY with a
// stable payload (AR/AW/W on both buses), W beat count vs AWLEN and WLAST,
// AxSIZE = 2, AxBURST = INCR/WRAP, INCR bursts inside a 4 KB page, ID bits
// [3:2] = 0, constant AxCACHE/AxPROT/AxLOCK, RREADY/BREADY never needed for
// progress (deadlock -> timeout with a state dump).
//
// Exit code: 0 = PASS, 1 = FAIL. Testbench messages go to stderr as
// "[TB] ..."; the console (UART TX + simctl putc) goes to stdout.

#include <algorithm>
#include <cstdarg>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <memory>
#include <random>
#include <string>
#include <unordered_map>
#include <vector>

#include "Vvexii_axi.h"
#ifdef VEXII_PROBE
#include "Vvexii_axi___024root.h"
#include "Vvexii_axi_vexii_axi.h"
#include "Vvexii_axi_VexiiArty.h"
#include "Vvexii_axi_VexiiRiscv.h"
#endif
#include "verilated.h"
#include "verilated_fst_c.h"

static uint64_t g_cycle = 0;

#define TBLOG(...) do { fprintf(stderr, "[TB] %10llu: ", (unsigned long long)g_cycle); \
                        fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } while (0)
#define QSPI_LOG(...) do { fprintf(stderr, "[TB] %10llu: QSPI ", (unsigned long long)g_cycle); \
                           fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } while (0)
#include "qspi_model.h"

// ---------------------------------------------------------------------------
// Plusargs
// ---------------------------------------------------------------------------
static int g_argc;
static char **g_argv;

static bool parg_flag(const char *name)
{
    std::string p = std::string("+") + name;
    for (int i = 1; i < g_argc; i++)
        if (p == g_argv[i] || std::string(g_argv[i]).rfind(p + "=", 0) == 0)
            return true;
    return false;
}

static bool parg_str(const char *name, std::string &out)
{
    std::string p = std::string("+") + name + "=";
    for (int i = 1; i < g_argc; i++)
        if (std::string(g_argv[i]).rfind(p, 0) == 0) {
            out = std::string(g_argv[i]).substr(p.size());
            return true;
        }
    return false;
}

static std::vector<std::string> parg_all(const char *name)
{
    std::vector<std::string> v;
    std::string p = std::string("+") + name + "=";
    for (int i = 1; i < g_argc; i++)
        if (std::string(g_argv[i]).rfind(p, 0) == 0)
            v.push_back(std::string(g_argv[i]).substr(p.size()));
    return v;
}

static uint64_t parg_u64(const char *name, uint64_t def)
{
    std::string s;
    if (!parg_str(name, s)) return def;
    return strtoull(s.c_str(), nullptr, 0);
}

static std::vector<uint8_t> read_file(const std::string &path)
{
    std::ifstream f(path, std::ios::binary);
    if (!f) { TBLOG("cannot open %s", path.c_str()); exit(1); }
    return std::vector<uint8_t>((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
}

// ---------------------------------------------------------------------------
// Memory map and memories
// ---------------------------------------------------------------------------
static const uint32_t ROM_BASE = 0x00000000, ROM_SIZE = 32 * 1024;
static const uint32_t DDR_BASE = 0x80000000, DDR_SIZE = 256u * 1024 * 1024;
static const uint32_t UART_BASE = 0x92000000, QSPI_BASE = 0x93000000, GPIO_BASE = 0x94000000;
static const uint32_t SIMCTL_BASE = 0x9F000000;

static std::vector<uint8_t> g_rom(ROM_SIZE, 0);

struct SparseRam {
    std::unordered_map<uint32_t, std::unique_ptr<uint8_t[]>> pages;
    uint8_t *page(uint32_t off) {
        auto &p = pages[off >> 12];
        if (!p) { p.reset(new uint8_t[4096]); memset(p.get(), 0xCC, 4096); }
        return p.get();
    }
    uint8_t rd8(uint32_t off) { return page(off)[off & 4095]; }
    uint32_t rd32(uint32_t off) { uint32_t v; memcpy(&v, page(off) + (off & 4095), 4); return v; }
    void wr8(uint32_t off, uint8_t v) { page(off)[off & 4095] = v; }
};
static SparseRam g_ddr;

static std::mt19937 g_rng(1);
static bool g_jitter = false;
static bool jit_stall(int pct) { return g_jitter && (int)(g_rng() % 100) < pct; }
static int jit_delay(int maxd) { return g_jitter ? (int)(g_rng() % (maxd + 1)) : 0; }

static uint64_t g_bus_log = 0;
static void bus_log(const char *fmt, uint32_t a, uint32_t b, uint32_t c, uint32_t d = 0)
{
    if (!g_bus_log) return;
    g_bus_log--;
    fprintf(stderr, "[TB] %10llu: ", (unsigned long long)g_cycle);
    fprintf(stderr, fmt, a, b, c, d);
    fputc('\n', stderr);
}

// ---------------------------------------------------------------------------
// Console (UART TX + simctl putc)
// ---------------------------------------------------------------------------
static std::string g_con;
static FILE *g_txlog = nullptr;
static bool g_echo = true;

static void con_putc(char c)
{
    g_con.push_back(c);
    if (g_echo) { fputc(c, stdout); fflush(stdout); }
    if (g_txlog) { fputc(c, g_txlog); fflush(g_txlog); }
}

// ---------------------------------------------------------------------------
// AXI UART-Lite (axi_uartlite_v2_0, 8N1, no parity)
// ---------------------------------------------------------------------------
struct Uart {
    std::deque<uint8_t> rxf, txf;
    bool overrun = false, frame = false, intr_en = false;
    int tx_shift = -1;
    uint64_t tx_busy = 0, tx_cycles = 1760;
    // interrupt logic of the IP (registered)
    bool rx_pre = false, tx_pre = false, intr = false;
    bool rd_rx = false, wr_tx = false;        // bus events in the current cycle
    uint64_t irq_pulses = 0, rx_overruns = 0, tx_drops = 0, pops = 0;
    uint64_t err_rd_empty = 0;

    uint32_t stat() const {
        return (rxf.empty() ? 0 : 1) | (rxf.size() >= 16 ? 2 : 0) | (txf.empty() ? 4 : 0) |
               (txf.size() >= 16 ? 8 : 0) | (intr_en ? 16 : 0) | (overrun ? 32 : 0) | (frame ? 64 : 0);
    }
    // resp: 0 OKAY, 2 SLVERR (RX read on an empty FIFO, like ip2bus_error)
    uint32_t read(uint32_t off, int &resp) {
        resp = 0;
        switch (off & 0xC) {
        case 0x0:
            rd_rx = true;
            if (rxf.empty()) { resp = 2; err_rd_empty++; TBLOG("UART: RX read on an empty FIFO -> SLVERR"); return 0; }
            { uint8_t b = rxf.front(); rxf.pop_front(); pops++; return b; }
        case 0x8: { uint32_t s = stat(); overrun = frame = false; return s; }
        default: return 0;
        }
    }
    int write(uint32_t off, uint32_t v, uint8_t strb) {
        if (!(strb & 1)) return 0;
        switch (off & 0xC) {
        case 0x4:
            wr_tx = true;
            if (txf.size() >= 16) { tx_drops++; TBLOG("UART TX FIFO full, byte 0x%02x dropped (SLVERR)", v & 0xFF); return 2; }
            txf.push_back(v & 0xFF);
            return 0;
        case 0xC:
            if (v & 1) txf.clear();
            if (v & 2) rxf.clear();
            intr_en = (v >> 4) & 1;
            return 0;
        default: return 0;
        }
    }
    bool rx_push(uint8_t b) {
        if (rxf.size() >= 16) { overrun = true; rx_overruns++; TBLOG("UART RX OVERRUN (byte 0x%02x lost)", b); return false; }
        rxf.push_back(b);
        return true;
    }
    size_t soc_reset() {
        size_t lost = txf.size() + (tx_shift >= 0 ? 1 : 0);
        rxf.clear(); txf.clear();
        overrun = frame = intr_en = false; tx_shift = -1; tx_busy = 0;
        rx_pre = tx_pre = intr = rd_rx = wr_tx = false;
        return lost;
    }
    // One clock edge
    void tick() {
        if (tx_shift >= 0 && --tx_busy == 0) { con_putc((char)tx_shift); tx_shift = -1; }
        if (tx_shift < 0 && !txf.empty()) {
            tx_shift = txf.front(); txf.pop_front();
            tx_busy = tx_cycles ? tx_cycles : 1;
        }
        bool rx_present = !rxf.empty(), tx_empty = txf.empty();
        bool nintr = intr_en && ((rx_present && !rx_pre) || (tx_empty && !tx_pre));
        rx_pre = rd_rx ? false : rx_present;
        tx_pre = wr_tx ? false : tx_empty;
        rd_rx = wr_tx = false;
        if (nintr) irq_pulses++;
        intr = nintr;
    }
};
static Uart g_uart;

// ---------------------------------------------------------------------------
// AXI UART16550 (PG143) register model, selected with +uart16550.
// Registers at UART_BASE + 0x1000 + 4 * index (8-bit, data lane 0):
//   0 RBR (R) / THR (W) / DLL (DLAB)   1 IER / DLM (DLAB)
//   2 IIR (R) / FCR (W)                3 LCR (bit 7 = DLAB)
//   4 MCR   5 LSR   6 MSR   7 SCR
// FIFOs 16 bytes (FCR bit 0), RX trigger level FCR[7:6] = 1/4/8/14.
// Interrupt (ip2intc_irpt) is a LEVEL, highest priority first:
//   RLS  (IER bit 2): LSR overrun                      IIR 0x6, LSR read clears
//   RDA  (IER bit 0): RX count >= trigger              IIR 0x4
//   CTI  (IER bit 0): RX not empty, no RX push/read
//                     for 4 character times            IIR 0xC
//   THRE (IER bit 1): TX FIFO empty; set on the empty edge and when ETBEI is
//                     enabled with an empty FIFO; cleared by an IIR read that
//                     reports it or by a THR write     IIR 0x2
// IIR bits [7:6] = 11 with FIFOs enabled. Line rate: character time
// 16 x (DLM:DLL) x (start + data + parity + stop bits) clocks, taken from the
// registers at the start of every character (TX) / every host byte (RX),
// unless +tx_cycles/+rx_cycles fix it.
// ---------------------------------------------------------------------------
struct Uart16550 {
    std::deque<uint8_t> rxf, txf;
    uint8_t ier = 0, lcr = 0, mcr = 0, scr = 0, dll = 0, dlm = 0, fcr = 0;
    bool fifo_en = false, oe = false, thre_ip = false;
    int tx_shift = -1;
    uint64_t tx_busy = 0, tx_cycles = 0, last_rx_act = 0;   // tx_cycles 0 = from the divisor
    static constexpr uint64_t DEF_CHAR = 1600;             // before a divisor is programmed
    uint64_t rx_overruns = 0, pops = 0, irq_rises = 0;
    uint64_t tx_chars = 0, tx_min = ~0ull, tx_max = 0;   // character times used for TX
    // RX pop statistics while stat_on (payload window of the host model)
    bool stat_on = false;
    uint64_t stat_pops = 0, first_pop = 0, last_pop = 0, max_gap = 0, max_fill = 0;
    bool irq = false;

    unsigned divisor() const { return (unsigned)dlm << 8 | dll; }
    unsigned char_bits() const {   // start + data + parity + stop (1.5 stop bits counted as 2)
        return 1 + 5 + (lcr & 3) + ((lcr & 8) ? 1 : 0) + ((lcr & 4) ? 2 : 1);
    }
    // clocks per character of the programmed line settings
    uint64_t line_char() const { return divisor() ? 16ull * divisor() * char_bits() : DEF_CHAR; }
    uint64_t char_cycles() const { return tx_cycles ? tx_cycles : line_char(); }
    unsigned trigger() const { static const unsigned t[4] = {1, 4, 8, 14}; return fifo_en ? t[fcr >> 6] : 1; }
    unsigned depth() const { return fifo_en ? 16 : 1; }
    bool cti() const { return !rxf.empty() && g_cycle - last_rx_act > 4 * char_cycles(); }
    uint8_t lsr() const {
        bool temt = txf.empty() && tx_shift < 0;
        return (rxf.empty() ? 0 : 1) | (oe ? 2 : 0) | (txf.empty() ? 0x20 : 0) | (temt ? 0x40 : 0);
    }
    uint8_t iir_id() const {
        if ((ier & 4) && oe) return 0x6;
        if ((ier & 1) && rxf.size() >= trigger()) return 0x4;
        if ((ier & 1) && cti()) return 0xC;
        if ((ier & 2) && thre_ip) return 0x2;
        return 0x1;
    }
    bool rx_push(uint8_t b) {
        last_rx_act = g_cycle;
        if (rxf.size() >= depth()) { oe = true; rx_overruns++; TBLOG("UART16550 RX OVERRUN (byte 0x%02x lost)", b); return false; }
        rxf.push_back(b);
        if (stat_on) max_fill = std::max<uint64_t>(max_fill, rxf.size());
        return true;
    }
    uint32_t read(uint32_t idx) {
        bool dlab = lcr & 0x80;
        switch (idx) {
        case 0:
            if (dlab) return dll;
            last_rx_act = g_cycle;
            if (rxf.empty()) return 0;
            {
                uint8_t b = rxf.front(); rxf.pop_front(); pops++;
                if (stat_on) {
                    if (stat_pops == 0) first_pop = g_cycle;
                    else max_gap = std::max(max_gap, g_cycle - last_pop);
                    last_pop = g_cycle; stat_pops++;
                }
                return b;
            }
        case 1: return dlab ? dlm : ier;
        case 2: {
            uint8_t id = iir_id();
            if (id == 0x2) thre_ip = false;
            return (fifo_en ? 0xC0 : 0) | id;
        }
        case 3: return lcr;
        case 4: return mcr;
        case 5: { uint8_t v = lsr(); oe = false; return v; }
        case 6: return 0xB0;            // CTS, DSR, DCD asserted
        default: return scr;
        }
    }
    void write(uint32_t idx, uint8_t v) {
        bool dlab = lcr & 0x80;
        switch (idx) {
        case 0:
            if (dlab) { dll = v; break; }
            thre_ip = false;
            if (txf.size() < depth()) txf.push_back(v);
            else TBLOG("UART16550 TX FIFO full, byte 0x%02x dropped", v);
            break;
        case 1:
            if (dlab) { dlm = v; break; }
            if ((v & 2) && !(ier & 2) && txf.empty()) thre_ip = true;   // ETBEI with an empty THR
            ier = v & 0x0F;
            break;
        case 2:
            fifo_en = v & 1;
            fcr = v & 0xC9;
            if (v & 2) { rxf.clear(); }
            if (v & 4) { txf.clear(); }
            break;
        case 3:
            {
                bool log = (lcr & 0x80) && !(v & 0x80);
                lcr = v;
                if (log) TBLOG("UART16550: divisor %u, LCR 0x%02x, %llu cycles/char%s", divisor(), v,
                               (unsigned long long)char_cycles(), tx_cycles ? " (fixed by +tx_cycles)" : "");
            }
            break;
        case 4: mcr = v; break;
        case 7: scr = v; break;
        default: break;
        }
    }
    // SoC reset: registers and FIFOs (statistics kept); returns the TX
    // characters lost (FIFO + the one being shifted out)
    size_t soc_reset() {
        size_t lost = txf.size() + (tx_shift >= 0 ? 1 : 0);
        rxf.clear(); txf.clear();
        ier = lcr = mcr = scr = dll = dlm = fcr = 0;
        fifo_en = oe = thre_ip = false;
        tx_shift = -1; tx_busy = 0; irq = false;
        return lost;
    }
    void tick() {
        if (tx_shift >= 0 && --tx_busy == 0) { con_putc((char)tx_shift); tx_shift = -1; }
        if (tx_shift < 0 && !txf.empty()) {
            tx_shift = txf.front(); txf.pop_front();
            tx_busy = char_cycles();
            tx_chars++; tx_min = std::min(tx_min, tx_busy); tx_max = std::max(tx_max, tx_busy);
            if (txf.empty()) thre_ip = true;            // FIFO became empty
        }
        bool n = iir_id() != 0x1;
        if (n && !irq) irq_rises++;
        irq = n;
    }
};
static Uart16550 g_u16;
static bool g_use16550 = false;

static void uart_stat(bool on) { g_u16.stat_on = on; }
static void uart_inject_oe() { if (g_use16550) { g_u16.oe = true; g_u16.rx_overruns++; } else { g_uart.overrun = true; } }
static bool uart_rx_push(uint8_t b) { return g_use16550 ? g_u16.rx_push(b) : g_uart.rx_push(b); }
static size_t uart_rx_count() { return g_use16550 ? g_u16.rxf.size() : g_uart.rxf.size(); }
static size_t uart_rx_depth() { return g_use16550 ? g_u16.depth() : 16; }
// host line rate when +rx_cycles is not given: the 16550 character time, UART-Lite 1760
static uint64_t uart_line_char() { return g_use16550 ? g_u16.line_char() : 1760; }

// ---------------------------------------------------------------------------
// SoC reset request (E10.3), see the header
// ---------------------------------------------------------------------------
static uint64_t g_srst_delay = 10, g_srst_hold = 2000;
static uint64_t g_srst_start_at = 0;     // cycle the reset starts (0 = none pending)
static uint64_t g_srst_release_at = 0;   // cycle aresetn is released (0 = not in reset)
static unsigned g_soc_resets = 0;

// ---------------------------------------------------------------------------
// AXI GPIO (dual channel): channel 1 = sw[3:0] inputs, channel 2 = 4 outputs
// (led[3:1] = bits [2:0], soft reset request = bit 3)
// ---------------------------------------------------------------------------
struct Gpio {
    uint32_t tri1 = 0xFFFFFFFF, data2 = 0, tri2 = 0xFFFFFFFF, sw = 0;
    uint64_t rd2 = 0, wr2 = 0;
    uint32_t read(uint32_t off) {
        switch (off & 0xC) {
        case 0x0: return sw & 0xF;
        case 0x4: return tri1;
        case 0x8: rd2++; TBLOG("GPIO DATA2 read -> 0x%08x", data2); return data2;
        default:  return tri2;
        }
    }
    void write(uint32_t off, uint32_t v) {
        switch (off & 0xC) {
        case 0x0: break;                   // inputs only
        case 0x4: tri1 = v; break;
        case 0x8:
            wr2++;
            TBLOG("GPIO DATA2 write 0x%08x (led[3:1]=0x%x, bit 3=%u)", v, v & 7, (v >> 3) & 1);
            if ((v & 8) && !(data2 & 8)) {
                if (g_srst_start_at || g_srst_release_at)
                    TBLOG("GPIO2 bit 3 rising edge ignored: SoC reset already pending/active");
                else {
                    g_srst_start_at = g_cycle + (g_srst_delay ? g_srst_delay : 1);
                    TBLOG("GPIO2 bit 3 rising edge: SoC reset request, reset starts at cycle %llu",
                          (unsigned long long)g_srst_start_at);
                }
            }
            data2 = v & 0xF;
            break;
        default: tri2 = v; break;
        }
    }
    void soc_reset() { tri1 = 0xFFFFFFFF; data2 = 0; tri2 = 0xFFFFFFFF; }
};
static Gpio g_gpio;

static AxiQspi g_qspi;
static bool g_qspi_absent = false;
static uint64_t g_qspi_axi_cycles = 8;
static bool in_qspi(uint32_t a) { return !g_qspi_absent && a - QSPI_BASE < 0x10000; }
// pBus accesses to the QSPI window, counted also when the controller is absent
static uint64_t g_qspi_win_rd = 0, g_qspi_win_wr = 0;
static bool in_qspi_win(uint32_t a) { return a - QSPI_BASE < 0x10000; }

// ---------------------------------------------------------------------------
// Testbench control
// ---------------------------------------------------------------------------
static bool g_finish = false;
static uint32_t g_finish_code = 0;
static uint32_t g_irq_level = 0;      // irq[31:2] from simctl
// irq_edge[31:1] (E7.1b): requested one-cycle pulse, level, scheduled pulse
static uint32_t g_edge_req = 0, g_edge_level = 0, g_edge_sched_mask = 1u << 3;
static uint64_t g_edge_sched_at = 0, g_edge_sched_last = 0, g_edge_pulses = 0;
static uint32_t g_edge_now = 0;       // irq_edge[31:1] (port bits << 1) driven in this cycle

static uint32_t simctl_read(uint32_t off)
{
    switch (off & 0xFC) {
    case 0x08: return (uint32_t)g_cycle;
    case 0x18: return (uint32_t)(g_use16550 ? g_u16.irq_rises : g_uart.irq_pulses);
    case 0x1C: return (uint32_t)g_edge_pulses;
    case 0x24: return (uint32_t)g_edge_sched_last;
    default: return 0;
    }
}

static void simctl_write(uint32_t off, uint32_t v)
{
    switch (off & 0xFC) {
    case 0x00: g_finish = true; g_finish_code = v; TBLOG("simctl finish code=%u", v); break;
    case 0x04: con_putc((char)(v & 0xFF)); break;
    case 0x0C: TBLOG("simctl value=0x%08x", v); break;
    case 0x10: TBLOG("simctl: UART RX byte 0x%02x injected", v & 0xFF); uart_rx_push(v & 0xFF); break;
    case 0x14:
        if ((v & ~3u) != g_irq_level) TBLOG("simctl: irq[31:2] level = 0x%08x", v & ~3u);
        g_irq_level = v & ~3u;
        break;
    case 0x1C: g_edge_req |= v & ~1u; break;
    case 0x20:
        if ((v & ~1u) != g_edge_level) TBLOG("simctl: irq_edge level = 0x%08x", v & ~1u);
        g_edge_level = v & ~1u;
        break;
    case 0x24: g_edge_sched_at = g_cycle + (v ? v : 1); break;
    case 0x28: g_edge_sched_mask = v & ~1u; break;
    default: break;
    }
}

// ---------------------------------------------------------------------------
// pBus address decoding (resp 0 OKAY, 2 SLVERR, 3 DECERR)
// ---------------------------------------------------------------------------
static uint64_t g_p_decerr = 0;
static uint64_t g_rom_writes = 0;          // pBus writes into the ROM/BRAM window
// pBus reads while the 16550 payload statistics are on (+rom_text_end splits
// ROM reads into instruction fetches (.text) and data (.rodata/.bss/stack))
static uint32_t g_rom_text_end = 0;
static uint64_t g_win_ar = 0, g_win_ar_uart = 0, g_win_ar_text = 0, g_win_ar_romdata = 0,
                g_win_ar_other = 0, g_win_ar_prot_i = 0, g_win_aw = 0;

static uint32_t pbus_read(uint32_t addr, int &resp)
{
    resp = 0;
    uint32_t a = addr & ~3u;
    if (in_qspi_win(a)) g_qspi_win_rd++;
    if (a - ROM_BASE < ROM_SIZE) { uint32_t v; memcpy(&v, &g_rom[a - ROM_BASE], 4); return v; }
    if (a - UART_BASE < 0x10000 && g_use16550)
        return (a - UART_BASE) - 0x1000 < 0x20 ? g_u16.read(((a - UART_BASE) - 0x1000) >> 2) : 0;
    if (a - UART_BASE < 0x10000) return g_uart.read(a - UART_BASE, resp);
    if (a - GPIO_BASE < 0x10000) return g_gpio.read(a - GPIO_BASE);
    if (in_qspi(a)) return g_qspi.read(a - QSPI_BASE, resp);
    if (a - SIMCTL_BASE < 0x100) return simctl_read(a - SIMCTL_BASE);
    resp = 3;
    g_p_decerr++;
    TBLOG("pBus DECERR read 0x%08x", addr);
    return 0xDEC0DE1C;
}

static int pbus_write(uint32_t addr, uint32_t data, uint8_t strb)
{
    uint32_t a = addr & ~3u;
    if (in_qspi_win(a)) g_qspi_win_wr++;
    if (a - ROM_BASE < ROM_SIZE) {
        for (int i = 0; i < 4; i++) if (strb & (1 << i)) g_rom[a - ROM_BASE + i] = data >> (8 * i);
        g_rom_writes++;
        return 0;
    }
    if (a - UART_BASE < 0x10000 && g_use16550) {
        if ((a - UART_BASE) - 0x1000 < 0x20 && (strb & 1)) g_u16.write(((a - UART_BASE) - 0x1000) >> 2, data & 0xFF);
        return 0;
    }
    if (a - UART_BASE < 0x10000) return g_uart.write(a - UART_BASE, data, strb);
    if (a - GPIO_BASE < 0x10000) { g_gpio.write(a - GPIO_BASE, data); return 0; }
    if (in_qspi(a)) { g_qspi.write(a - QSPI_BASE, data, strb); return 0; }
    if (a - SIMCTL_BASE < 0x100) { simctl_write(a - SIMCTL_BASE, data); return 0; }
    g_p_decerr++;
    TBLOG("pBus DECERR write 0x%08x data 0x%08x", addr, data);
    return 3;
}

// ---------------------------------------------------------------------------
// Master protocol checks
// ---------------------------------------------------------------------------
static uint64_t g_axi_viol = 0;

static void violation(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void violation(const char *fmt, ...)
{
    g_axi_viol++;
    if (g_axi_viol > 20) return;
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "[TB] %10llu: AXI VIOLATION: ", (unsigned long long)g_cycle);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}

// VALID must stay asserted with a stable payload until READY (AXI A3.2.1)
struct Hold {
    const char *ch;
    bool pend = false;
    uint64_t payload = 0;
    void check(bool valid, bool ready, uint64_t pl) {
        if (pend && !valid)
            violation("%s: VALID dropped before READY (payload 0x%llx)", ch, (unsigned long long)payload);
        else if (pend && pl != payload)
            violation("%s: payload changed while waiting for READY (0x%llx -> 0x%llx)", ch,
                      (unsigned long long)payload, (unsigned long long)pl);
        pend = valid && !ready;
        payload = pl;
    }
};

// ---------------------------------------------------------------------------
// pBus: AXI4-Lite slave
// ---------------------------------------------------------------------------
struct LiteRsp { int delay; uint32_t data; int resp; };

struct PBus {
    std::deque<LiteRsp> r, b;
    std::deque<uint32_t> aw;
    std::deque<std::pair<uint32_t, uint8_t>> w;
    int lat = 2;
    int aw_mode = 0;
    bool arready = false, awready = false, wready = false, rvalid = false, bvalid = false;
    uint64_t reads = 0, writes = 0, w_before_aw = 0;
    Hold h_ar{"pBus AR"}, h_aw{"pBus AW"}, h_w{"pBus W"};

    void drive(Vvexii_axi *t) {
        arready = r.size() < 2 && !jit_stall(30);
        awready = aw.size() < 2 && !jit_stall(30) && (aw_mode == 0 || w.size() > aw.size());
        wready = w.size() < 2 && !jit_stall(30);
        rvalid = !r.empty() && r.front().delay <= 0;
        bvalid = !b.empty() && b.front().delay <= 0;
        t->m_axi_periph_arready = arready;
        t->m_axi_periph_awready = awready;
        t->m_axi_periph_wready = wready;
        t->m_axi_periph_rvalid = rvalid;
        t->m_axi_periph_rdata = rvalid ? r.front().data : 0;
        t->m_axi_periph_rresp = rvalid ? r.front().resp : 0;
        t->m_axi_periph_bvalid = bvalid;
        t->m_axi_periph_bresp = bvalid ? b.front().resp : 0;
    }
    // Sample the handshakes of the current cycle (before the rising edge)
    void sample(Vvexii_axi *t) {
        h_ar.check(t->m_axi_periph_arvalid, arready, t->m_axi_periph_araddr);
        h_aw.check(t->m_axi_periph_awvalid, awready, t->m_axi_periph_awaddr);
        h_w.check(t->m_axi_periph_wvalid, wready, ((uint64_t)t->m_axi_periph_wstrb << 32) | t->m_axi_periph_wdata);
        if (t->m_axi_periph_arvalid && arready) {
            uint32_t a = t->m_axi_periph_araddr;
            if (g_u16.stat_on) {
                g_win_ar++;
                if (t->m_axi_periph_arprot & 4) g_win_ar_prot_i++;
                if (a - UART_BASE < 0x10000) g_win_ar_uart++;
                else if (a - ROM_BASE < ROM_SIZE) { if (a < g_rom_text_end) g_win_ar_text++; else g_win_ar_romdata++; }
                else g_win_ar_other++;
            }
            int resp; uint32_t d = pbus_read(a, resp);
            bus_log("pBus AR 0x%08x -> 0x%08x resp %u", a, d, resp);
            r.push_back({lat - 1 + jit_delay(6) + (in_qspi(a) ? (int)g_qspi_axi_cycles : 0), d, resp});
            reads++;
        }
        if (rvalid && t->m_axi_periph_rready) r.pop_front();
        bool aw_hs = t->m_axi_periph_awvalid && awready, w_hs = t->m_axi_periph_wvalid && wready;
        if (w_hs && !aw_hs && aw.size() <= w.size()) w_before_aw++;
        if (aw_hs) { aw.push_back(t->m_axi_periph_awaddr); if (g_u16.stat_on) g_win_aw++; }
        if (w_hs) w.push_back({t->m_axi_periph_wdata, t->m_axi_periph_wstrb});
        if (bvalid && t->m_axi_periph_bready) b.pop_front();
        while (!aw.empty() && !w.empty()) {
            bus_log("pBus AW 0x%08x W 0x%08x strb %x", aw.front(), w.front().first, w.front().second);
            int resp = pbus_write(aw.front(), w.front().first, w.front().second);
            b.push_back({lat - 1 + jit_delay(6) + (in_qspi(aw.front()) ? (int)g_qspi_axi_cycles : 0), 0, resp});
            aw.pop_front(); w.pop_front();
            writes++;
        }
    }
    void age() {
        if (!r.empty() && r.front().delay > 0) r.front().delay--;
        if (!b.empty() && b.front().delay > 0) b.front().delay--;
    }
    // SoC reset: outstanding transactions dropped (the interconnect is reset too)
    size_t soc_reset() {
        size_t n = r.size() + b.size() + aw.size() + w.size();
        r.clear(); b.clear(); aw.clear(); w.clear();
        arready = awready = wready = rvalid = bvalid = false;
        h_ar.pend = h_aw.pend = h_w.pend = false;
        return n;
    }
};

// ---------------------------------------------------------------------------
// mBus: AXI4 slave, MIG-like DDR model
// ---------------------------------------------------------------------------
static uint32_t beat_addr(uint32_t start, unsigned beat, int burst, int len)
{
    if (burst == 0) return start & ~3u;
    if (burst == 2) {
        uint32_t bytes = (len + 1) * 4;
        uint32_t base = start & ~(bytes - 1);
        return base + ((start - base + beat * 4) & (bytes - 1));
    }
    return (start & ~3u) + beat * 4;
}

static bool in_ddr(uint32_t a) { return a - DDR_BASE < DDR_SIZE; }

struct RBurst { std::vector<uint32_t> data; int id, resp; size_t beat = 0; int delay; uint32_t addr; };
struct WAddr { uint32_t addr; int len, burst, id; };
struct WBeat { uint32_t data; uint8_t strb; bool last; };
struct BRsp { int id, resp, delay; };

struct MBus {
    std::deque<RBurst> rq;
    std::deque<WAddr> awq;
    std::deque<WBeat> wq;
    std::deque<BRsp> bq;
    int lat = 12;
    int aw_mode = 0;
    bool w_needs_aw = false, r_ooo = false;
    int cur = -1;                         // index in rq of the burst being returned
    bool arready = false, awready = false, wready = false, rvalid = false, bvalid = false;
    uint64_t reads = 0, writes = 0, w_before_aw = 0, aw_after_wlast = 0, ooo = 0, decerr = 0;
    uint64_t ids_seen = 0;
    size_t max_rq = 0;                    // most read bursts outstanding at once
    Hold h_ar{"mBus AR"}, h_aw{"mBus AW"}, h_w{"mBus W"};

    // W bursts in wq: completed (WLAST seen) and started
    void wbursts(size_t &done, size_t &started) const {
        done = 0; bool partial = false;
        for (auto &b : wq) { if (b.last) { done++; partial = false; } else partial = true; }
        started = done + (partial ? 1 : 0);
    }
    int pick() {
        if (cur >= 0) return cur;
        if (rq.empty()) return -1;
        if (!r_ooo) return rq.front().delay <= 0 ? 0 : -1;
        // first burst of every ID whose latency elapsed; random choice
        std::vector<int> cand; uint32_t seen = 0;
        for (size_t i = 0; i < rq.size(); i++) {
            uint32_t m = 1u << (rq[i].id & 31);
            if (seen & m) continue;
            seen |= m;
            if (rq[i].delay <= 0) cand.push_back((int)i);
        }
        if (cand.empty()) return -1;
        int c = cand[g_rng() % cand.size()];
        if (c != 0) ooo++;
        return c;
    }
    void drive(Vvexii_axi *t) {
        size_t done, started; wbursts(done, started);
        arready = rq.size() < 8 && !jit_stall(30);
        bool aw_ok = aw_mode == 0 || (aw_mode == 1 ? started > awq.size() : done > awq.size());
        awready = awq.size() < 8 && !jit_stall(30) && aw_ok;
        wready = wq.size() < 64 && !jit_stall(30) && (!w_needs_aw || !awq.empty());
        cur = pick();
        rvalid = cur >= 0 && !jit_stall(20);
        t->m_axi_mem_arready = arready;
        t->m_axi_mem_awready = awready;
        t->m_axi_mem_wready = wready;
        t->m_axi_mem_rvalid = rvalid;
        if (rvalid) {
            RBurst &rb = rq[cur];
            t->m_axi_mem_rdata = rb.data[rb.beat];
            t->m_axi_mem_rresp = rb.resp;
            t->m_axi_mem_rid = rb.id;
            t->m_axi_mem_rlast = rb.beat + 1 == rb.data.size();
        } else {
            t->m_axi_mem_rdata = 0; t->m_axi_mem_rresp = 0; t->m_axi_mem_rid = 0; t->m_axi_mem_rlast = 0;
        }
        bvalid = !bq.empty() && bq.front().delay <= 0;
        t->m_axi_mem_bvalid = bvalid;
        t->m_axi_mem_bid = bvalid ? bq.front().id : 0;
        t->m_axi_mem_bresp = bvalid ? bq.front().resp : 0;
    }
    void check_ax(const char *ch, uint32_t addr, int len, int size, int burst, int id, int cache, int prot, int lock) {
        if (size != 2) violation("%s: AxSIZE %d != 2 (32-bit), addr 0x%08x", ch, size, addr);
        if (burst != 1 && burst != 2) violation("%s: AxBURST %d unsupported, addr 0x%08x", ch, burst, addr);
        if (burst == 1 && ((addr & 0xFFF) + (len + 1) * 4) > 0x1000) violation("%s: INCR burst crosses 4 KB: addr 0x%08x len %d", ch, addr, len);
        if (burst == 2 && (len != 1 && len != 3 && len != 7 && len != 15)) violation("%s: WRAP len %d, addr 0x%08x", ch, len, addr);
        if (id & 0xC) violation("%s: ID 0x%x uses bits [3:2], addr 0x%08x", ch, id, addr);
        if (cache != 3 || prot != 0 || lock != 0) violation("%s: AxCACHE/PROT/LOCK %d/%d/%d not constant, addr 0x%08x", ch, cache, prot, lock, addr);
        ids_seen |= 1ull << (id & 63);
    }
    void sample(Vvexii_axi *t, uint64_t &first_ifetch, int ifetch_id) {
        h_ar.check(t->m_axi_mem_arvalid, arready,
                   ((uint64_t)t->m_axi_mem_arid << 48) | ((uint64_t)t->m_axi_mem_arlen << 40) |
                   ((uint64_t)t->m_axi_mem_arburst << 36) | ((uint64_t)t->m_axi_mem_arsize << 32) | t->m_axi_mem_araddr);
        h_aw.check(t->m_axi_mem_awvalid, awready,
                   ((uint64_t)t->m_axi_mem_awid << 48) | ((uint64_t)t->m_axi_mem_awlen << 40) |
                   ((uint64_t)t->m_axi_mem_awburst << 36) | ((uint64_t)t->m_axi_mem_awsize << 32) | t->m_axi_mem_awaddr);
        h_w.check(t->m_axi_mem_wvalid, wready,
                  ((uint64_t)t->m_axi_mem_wlast << 36) | ((uint64_t)t->m_axi_mem_wstrb << 32) | t->m_axi_mem_wdata);
        if (t->m_axi_mem_arvalid && arready) {
            uint32_t a = t->m_axi_mem_araddr; int len = t->m_axi_mem_arlen, bu = t->m_axi_mem_arburst, id = t->m_axi_mem_arid;
            check_ax("AR", a, len, t->m_axi_mem_arsize, bu, id, t->m_axi_mem_arcache, t->m_axi_mem_arprot, t->m_axi_mem_arlock);
            bus_log("mBus AR 0x%08x id %u len %u burst %u", a, id, len, bu);
            if (!first_ifetch && id == ifetch_id && in_ddr(a)) first_ifetch = g_cycle ? g_cycle : 1;
            RBurst rb; rb.id = id; rb.resp = 0; rb.addr = a;
            rb.delay = lat - 1 + jit_delay(24);
            for (int i = 0; i <= len; i++) {
                uint32_t ba = beat_addr(a, i, bu, len);
                if (in_ddr(ba)) rb.data.push_back(g_ddr.rd32(ba - DDR_BASE));
                else { rb.data.push_back(0xDEC0DE1C); rb.resp = 3; }
            }
            if (rb.resp) { decerr++; TBLOG("mBus DECERR read 0x%08x len %d", a, len); }
            rq.push_back(std::move(rb));
            max_rq = std::max(max_rq, rq.size());
            reads++;
        }
        if (rvalid && t->m_axi_mem_rready) {
            RBurst &rb = rq[cur];
            if (++rb.beat == rb.data.size()) { rq.erase(rq.begin() + cur); cur = -1; }
        }
        bool aw_hs = t->m_axi_mem_awvalid && awready, w_hs = t->m_axi_mem_wvalid && wready;
        if (w_hs) {
            size_t done, started; wbursts(done, started);
            // a beat that starts a new burst whose AW is not yet accepted
            bool new_burst = started == done;
            if (new_burst && !aw_hs && awq.size() <= done) w_before_aw++;
        }
        if (aw_hs) {
            int len = t->m_axi_mem_awlen;
            check_ax("AW", t->m_axi_mem_awaddr, len, t->m_axi_mem_awsize, t->m_axi_mem_awburst, t->m_axi_mem_awid,
                     t->m_axi_mem_awcache, t->m_axi_mem_awprot, t->m_axi_mem_awlock);
            size_t done, started; wbursts(done, started);
            if (done > awq.size()) aw_after_wlast++;
            bus_log("mBus AW 0x%08x id %u len %u burst %u", t->m_axi_mem_awaddr, t->m_axi_mem_awid, len, t->m_axi_mem_awburst);
            awq.push_back({t->m_axi_mem_awaddr, len, (int)t->m_axi_mem_awburst, (int)t->m_axi_mem_awid});
            writes++;
        }
        if (w_hs) wq.push_back({t->m_axi_mem_wdata, (uint8_t)t->m_axi_mem_wstrb, (bool)t->m_axi_mem_wlast});
        if (bvalid && t->m_axi_mem_bready) bq.pop_front();
        // apply complete bursts: AW[i] <-> i-th W burst
        while (!awq.empty()) {
            size_t n = 0;
            while (n < wq.size() && !wq[n].last) n++;
            if (n == wq.size()) {
                if (wq.size() > (size_t)awq.front().len + 1)
                    violation("mBus W: more beats than AWLEN+1 without WLAST (len %d, beats %zu)", awq.front().len, wq.size());
                break;
            }
            n++;
            WAddr aw = awq.front();
            if ((int)n != aw.len + 1) violation("mBus W: burst of %zu beats for AWLEN+1 = %d", n, aw.len + 1);
            int resp = 0;
            for (size_t i = 0; i < n; i++) {
                uint32_t ba = beat_addr(aw.addr, i, aw.burst, aw.len);
                if (!in_ddr(ba)) { resp = 3; continue; }
                for (int k = 0; k < 4; k++)
                    if (wq[i].strb & (1u << k)) g_ddr.wr8(ba - DDR_BASE + k, (wq[i].data >> (8 * k)) & 0xFF);
            }
            if (resp) { decerr++; TBLOG("mBus DECERR write 0x%08x", aw.addr); }
            bq.push_back({aw.id, resp, lat - 1 + jit_delay(24)});
            wq.erase(wq.begin(), wq.begin() + n);
            awq.pop_front();
        }
    }
    void age() {
        for (auto &r : rq) if (r.delay > 0) r.delay--;
        if (!bq.empty() && bq.front().delay > 0) bq.front().delay--;
    }
    // SoC reset: outstanding transactions dropped (MIG AXI shim reset);
    // incomplete W bursts are not written
    size_t soc_reset() {
        size_t n = rq.size() + awq.size() + wq.size() + bq.size();
        rq.clear(); awq.clear(); wq.clear(); bq.clear();
        cur = -1;
        arready = awready = wready = rvalid = bvalid = false;
        h_ar.pend = h_aw.pend = h_w.pend = false;
        return n;
    }
};

// ---------------------------------------------------------------------------
// UART RX feeder: raw stream or uart_load.py host model
// ---------------------------------------------------------------------------
struct RxFeeder {
    std::vector<uint8_t> data;
    size_t pos = 0;
    bool proto = false, started = false, send_rest = false;
    std::string after;
    uint64_t cycles = 1760, next = 0, last_push = 0;
    bool auto_rate = false;               // cycles follow the UART line settings
    uint64_t rate_min = ~0ull, rate_max = 0;   // byte intervals used (rate limited mode)
    size_t cur = 0;                       // cursor in g_con
    enum { WAIT_PROMPT, SEND_HDR, WAIT_K, SEND_PAYLOAD, WAIT_DOT, WAIT_RESULT, WAIT_SEGLINE, SEND_REST, DONE } st = WAIT_PROMPT;
    bool cont = false;                    // current frame: entry 0xFFFFFFFF (more frames follow)
    size_t frame_start = 0, frame_end = 0, block_sent = 0;
    int frames = 0, frames_ok = 0, frames_err = 0;
    int oe_frame = -1; size_t oe_byte = 0;   // +rx_oe_at=<frame>:<payload byte>

    bool seen(const char *pat) {
        size_t p = g_con.find(pat, cur);
        if (p == std::string::npos) return false;
        cur = p + strlen(pat);
        return true;
    }
    bool seen_line(const char *pat, std::string &line) {
        size_t p = g_con.find(pat, cur);
        if (p == std::string::npos) return false;
        size_t nl = g_con.find('\n', p);
        if (nl == std::string::npos) return false;
        line = g_con.substr(p, nl - p);
        while (!line.empty() && line.back() == '\r') line.pop_back();
        cur = nl + 1;
        return true;
    }
    bool send_byte() {
        if (cycles == 0) { if (uart_rx_count() >= uart_rx_depth()) return false; }
        else {
            if (g_cycle < next) return false;
            uint64_t c = auto_rate ? uart_line_char() : cycles;
            rate_min = std::min(rate_min, c); rate_max = std::max(rate_max, c);
            next = g_cycle + c;
        }
        uart_rx_push(data[pos++]);
        last_push = g_cycle;
        if (proto && frames - 1 == oe_frame && pos == frame_start + 24 + oe_byte + 1) {
            TBLOG("host: line overrun injected after payload byte %zu of frame %d", oe_byte, oe_frame);
            uart_inject_oe();
        }
        return true;
    }
    // start sending the frame at frame_start (header fields from the data)
    void begin_frame() {
        if (frame_start + 24 > data.size()) { TBLOG("host: truncated frame"); st = DONE; return; }
        const uint8_t *h = &data[frame_start];
        uint32_t size = h[8] | (h[9] << 8) | (h[10] << 16) | ((uint32_t)h[11] << 24);
        uint32_t addr = h[4] | (h[5] << 8) | (h[6] << 16) | ((uint32_t)h[7] << 24);
        uint32_t entry = h[12] | (h[13] << 8) | (h[14] << 16) | ((uint32_t)h[15] << 24);
        cont = entry == 0xFFFFFFFFu;
        frame_end = std::min(data.size(), frame_start + 24 + (size_t)size);
        TBLOG("host: frame %d load=0x%08x size=%u entry=0x%08x%s", frames, addr, size, entry, cont ? " (more follow)" : "");
        cur = g_con.size();
        pos = frame_start; next = std::max(next, g_cycle); st = SEND_HDR; frames++;
    }
    void tick() {
        if (data.empty() || st == DONE) return;
        if (!proto) {
            if (!started) {
                if (after.empty() || seen(after.c_str())) { started = true; next = g_cycle; TBLOG("RX start (%zu bytes)", data.size()); }
                else return;
            }
            if (pos < data.size()) send_byte(); else st = DONE;
            return;
        }
        std::string line;
        switch (st) {
        case WAIT_PROMPT:
            if (frame_start >= data.size()) {
                st = DONE;
                TBLOG("host: all %d frames sent (%d OK, %d rejected/CRC ERR)", frames, frames_ok, frames_err);
                return;
            }
            if (!seen(after.c_str())) return;
            if (frames > 0) TBLOG("host: prompt %llu cycles after the last RX byte", (unsigned long long)(g_cycle - last_push));
            begin_frame();
            break;
        case SEND_HDR:
            send_byte();
            if (pos == frame_start + 24) st = WAIT_K;
            break;
        case WAIT_K: {
            size_t k = g_con.find('K', cur), e = g_con.find("E ", cur);
            if (e != std::string::npos && (k == std::string::npos || e < k)) {
                if (seen_line("E ", line)) {
                    TBLOG("host: header rejected: %s", line.c_str());
                    frames_err++; frame_start = frame_end;
                    if (send_rest && pos < frame_end) { TBLOG("host: keeps sending the rest of the frame (%zu bytes)", frame_end - pos); st = SEND_REST; }
                    else st = WAIT_PROMPT;
                }
            } else if (k != std::string::npos) {
                cur = k + 1; TBLOG("host: 'K' received, sending payload"); block_sent = 0; st = SEND_PAYLOAD; uart_stat(true);
            }
            break;
        }
        case SEND_PAYLOAD:
            if (pos >= frame_end) { st = WAIT_RESULT; break; }
            {
                std::string l2;
                if (seen_line("E ", l2)) { TBLOG("host: aborted: %s", l2.c_str()); frames_err++; frame_start = frame_end; st = WAIT_PROMPT; uart_stat(false); break; }
            }
            if (send_byte() && ++block_sent == 65536) { block_sent = 0; st = WAIT_DOT; }
            break;
        case WAIT_DOT: {
            size_t d = g_con.find('.', cur);
            if (d != std::string::npos) { cur = d + 1; TBLOG("host: '.' received"); st = SEND_PAYLOAD; }
            else if (seen_line("E ", line)) { TBLOG("host: aborted: %s", line.c_str()); frames_err++; frame_start = frame_end; st = WAIT_PROMPT; uart_stat(false); }
            break;
        }
        case WAIT_RESULT:
            if (g_con.size() > cur) uart_stat(false);
            if (seen("OK\r\n")) { TBLOG("host: OK"); frames_ok++; frame_start = frame_end; st = cont ? WAIT_SEGLINE : WAIT_PROMPT; }
            else if (seen("CRC ERR")) { TBLOG("host: CRC ERR"); frames_err++; frame_start = frame_end; st = WAIT_PROMPT; }
            else if (seen_line("E ", line)) { TBLOG("host: aborted: %s", line.c_str()); frames_err++; frame_start = frame_end; st = WAIT_PROMPT; }
            break;
        case WAIT_SEGLINE:
            // non-last frame: like uart_load.py, send the next header as soon
            // as the segment line ("..., more follow") is complete
            if (seen_line("UART: segment ", line)) {
                TBLOG("host: segment line \"%s\"", line.c_str());
                if (frame_start >= data.size()) { TBLOG("host: no further frame in the data"); st = DONE; break; }
                begin_frame();
            } else if (seen_line("E ", line)) { TBLOG("host: aborted: %s", line.c_str()); frames_err++; st = WAIT_PROMPT; }
            break;
        case SEND_REST:
            if (pos >= frame_end) { TBLOG("host: rest of the rejected frame sent"); cur = g_con.size(); st = WAIT_PROMPT; break; }
            send_byte();
            break;
        case DONE: break;
        }
    }
};
static RxFeeder g_rx;

#ifdef VEXII_PROBE
// ---------------------------------------------------------------------------
// Core probe (E4-VS): traps, xrets and MTOPI reads, sampled after every rising
// edge from signals made public by tb/probe.vlt. Trap FSM states (VexiiArty.v):
// 7 = TRAP_APPLY, 9 = XRET_APPLY; CSR FSM 1 = READ; REG_CSR_4016 = CSR 0xFB0
// (mtopi) selected.
// ---------------------------------------------------------------------------
#define CORE(x) (t->rootp->vexii_axi->u_core->vexiis_0_logic_core->x)
struct Probe {
    FILE *log = nullptr;
    uint64_t max_lines = 100000, lines = 0;
    unsigned prev_trap = 0, prev_csr = 0;
    // statistics
    uint64_t traps = 0, irq_m[32] = {0}, irq_s[32] = {0}, exc_m[32] = {0}, exc_s[32] = {0};
    uint64_t xret_to[4] = {0};
    uint64_t mtopi_reads = 0, mtopi_zero = 0, mtopi_val[32] = {0};
    // per M-mode interrupt trap: MTOPI reads until the first zero
    bool in_mirq = false; unsigned mirq_code = 0; uint64_t mirq_cycle = 0;
    unsigned mirq_reads = 0, mirq_nonzero = 0;
    uint64_t mirq_traps = 0, mirq_no_read = 0, mirq_first_zero = 0, mirq_max_nonzero = 0, mirq_loops = 0;
    uint64_t mirq_mismatch = 0;      // first MTOPI IID != mcause code
    uint64_t mtip_rise = 0, mtip_rise_enabled = 0, mtip_lat_max = 0, mtip_lat_sum = 0, mtip_lat_n = 0;
    bool prev_mtip = false; uint64_t mtip_since = 0; bool mtip_wait = false;
    uint64_t mtip_stuck_max = 0;     // longest MTIP & MTIE & (priv < M or MIE) without a trap

    void init() {
        std::string f;
        if (parg_str("trap_log", f)) log = fopen(f.c_str(), "w");
        max_lines = parg_u64("probe_max", 100000);
    }
    void line(const char *fmt, ...) __attribute__((format(printf, 2, 3))) {
        if (!log || lines >= max_lines) return;
        lines++;
        va_list ap; va_start(ap, fmt);
        fprintf(log, "%10llu ", (unsigned long long)g_cycle);
        vfprintf(log, fmt, ap); fputc('\n', log);
        va_end(ap);
    }
    void end_mirq() {
        if (!in_mirq) return;
        in_mirq = false;
        if (mirq_reads == 0) mirq_no_read++;
        if (mirq_nonzero > mirq_max_nonzero) mirq_max_nonzero = mirq_nonzero;
        if (mirq_nonzero > 1) mirq_loops++;
    }
    void tick(Vvexii_axi *t) {
        unsigned st = CORE(TrapPlugin_logic_harts_0_trap_fsm_stateReg);
        unsigned priv = CORE(PrivilegedPlugin_logic_harts_0_privilege);
        bool mtip = CORE(PrivilegedPlugin_logic_harts_0_m_ip_mtip);
        bool mtie = CORE(PrivilegedPlugin_logic_harts_0_m_ie_mtie);
        bool mie = CORE(PrivilegedPlugin_logic_harts_0_m_status_mie);
        if (st == 7 && prev_trap != 7) {
            bool irq = CORE(TrapPlugin_logic_harts_0_trap_fsm_buffer_trap_interrupt);
            unsigned code = CORE(TrapPlugin_logic_harts_0_trap_fsm_buffer_trap_code) & 31;
            unsigned tp = CORE(TrapPlugin_logic_harts_0_trap_fsm_buffer_trap_targetPrivilege);
            uint32_t pc = CORE(TrapPlugin_logic_harts_0_trap_pending_pc);
            traps++;
            if (tp == 3) (irq ? irq_m : exc_m)[code]++; else (irq ? irq_s : exc_s)[code]++;
            line("TRAP %s %2u -> %c from %c pc=0x%08x mip.MTIP=%d mie.MTIE=%d",
                 irq ? "irq" : "exc", code, "US?M"[tp & 3], "US?M"[priv & 3], pc, mtip, mtie);
            if (tp == 3 && irq) {
                end_mirq();
                in_mirq = true; mirq_code = code; mirq_cycle = g_cycle;
                mirq_reads = mirq_nonzero = 0; mirq_traps++;
            }
            if (irq && code == 7 && mtip_wait) {
                uint64_t l = g_cycle - mtip_since;
                mtip_lat_max = std::max(mtip_lat_max, l); mtip_lat_sum += l; mtip_lat_n++;
                mtip_wait = false;
            }
        }
        if (st == 9 && prev_trap != 9) {
            unsigned tp = CORE(TrapPlugin_logic_harts_0_trap_pending_xret_targetPrivilege) & 3;
            xret_to[tp]++;
            line("XRET from %c -> %c", "US?M"[priv & 3], "US?M"[tp]);
            end_mirq();
        }
        prev_trap = st;
        unsigned cs = CORE(CsrAccessPlugin_logic_fsm_stateReg);
        if (cs == 1 && prev_csr != 1 && CORE(REG_CSR_4016) && CORE(CsrAccessPlugin_logic_fsm_interface_read)) {
            uint32_t v = CORE(CsrAccessPlugin_logic_fsm_readLogic_csrValue);
            unsigned iid = (v >> 16) & 31;
            mtopi_reads++;
            if (!v) mtopi_zero++; else mtopi_val[iid]++;
            line("MTOPI read 0x%08x (iid %u) mip.MTIP=%d mie.MTIE=%d", v, iid, mtip, mtie);
            if (in_mirq) {
                if (mirq_reads == 0) {
                    if (!v) mirq_first_zero++;
                    else if (iid != mirq_code) mirq_mismatch++;
                }
                mirq_reads++;
                if (v) mirq_nonzero++;
            }
        }
        prev_csr = cs;
        // MTIP: rising edges and time until the M-mode timer trap while it is
        // pending, enabled and globally enabled for M (priv < M or MIE = 1)
        if (mtip && !prev_mtip) mtip_rise++;
        bool armed = mtip && mtie && (priv < 3 || mie);
        if (armed && !mtip_wait) { mtip_wait = true; mtip_since = g_cycle; mtip_rise_enabled++; }
        if (!armed && mtip_wait && st != 7) {
            // disarmed without a trap (e.g. software cleared MTIE in M-mode)
            mtip_stuck_max = std::max(mtip_stuck_max, g_cycle - mtip_since);
            mtip_wait = false;
        }
        if (mtip_wait) mtip_stuck_max = std::max(mtip_stuck_max, g_cycle - mtip_since);
        prev_mtip = mtip;
    }
    void summary() {
        end_mirq();
        TBLOG("probe: traps=%llu xret->M=%llu xret->S=%llu xret->U=%llu",
              (unsigned long long)traps, (unsigned long long)xret_to[3], (unsigned long long)xret_to[1],
              (unsigned long long)xret_to[0]);
        for (int c = 0; c < 32; c++) {
            if (irq_m[c]) TBLOG("probe: M-mode interrupt code %d: %llu", c, (unsigned long long)irq_m[c]);
            if (irq_s[c]) TBLOG("probe: S-mode interrupt code %d: %llu", c, (unsigned long long)irq_s[c]);
            if (exc_m[c]) TBLOG("probe: M-mode exception code %d: %llu", c, (unsigned long long)exc_m[c]);
            if (exc_s[c]) TBLOG("probe: S-mode exception code %d: %llu", c, (unsigned long long)exc_s[c]);
        }
        TBLOG("probe: MTOPI reads=%llu zero=%llu iid7=%llu iid3=%llu iid11=%llu other=%llu",
              (unsigned long long)mtopi_reads, (unsigned long long)mtopi_zero, (unsigned long long)mtopi_val[7],
              (unsigned long long)mtopi_val[3], (unsigned long long)mtopi_val[11],
              (unsigned long long)(mtopi_reads - mtopi_zero - mtopi_val[7] - mtopi_val[3] - mtopi_val[11]));
        TBLOG("probe: M-mode interrupt traps=%llu without MTOPI read=%llu first MTOPI=0 (spurious)=%llu "
              "first IID != mcause=%llu max non-zero MTOPI per trap=%llu traps with >1 non-zero MTOPI=%llu",
              (unsigned long long)mirq_traps, (unsigned long long)mirq_no_read, (unsigned long long)mirq_first_zero,
              (unsigned long long)mirq_mismatch, (unsigned long long)mirq_max_nonzero, (unsigned long long)mirq_loops);
        TBLOG("probe: MTIP rising edges=%llu armed (MTIP&MTIE&enabled)=%llu, trap latency max=%llu avg=%.1f cycles (n=%llu), "
              "longest armed without trap=%llu cycles",
              (unsigned long long)mtip_rise, (unsigned long long)mtip_rise_enabled, (unsigned long long)mtip_lat_max,
              mtip_lat_n ? (double)mtip_lat_sum / mtip_lat_n : 0.0, (unsigned long long)mtip_lat_n,
              (unsigned long long)mtip_stuck_max);
        if (log) fclose(log);
    }
};
#undef CORE

// PLIC source 3 = gateway index 2 of TilelinkPlicEdge (sources 1..31 -> 0..30).
// tick() runs after the rising edge: prev = state before the edge, cur = after.
// (Verilator inlines TilelinkPlicEdge into VexiiArty)
#define GW(x) (t->rootp->vexii_axi->u_core->peripheral_plic_intc_thread_logic__DOT__gateways_2_##x)
struct PlicEdgeMon {
    struct St { bool ip, wc, pend; };
    St prev{false, false, false};
    bool prev_src = false;
    uint64_t rises = 0, free_ = 0, queued = 0, in_service = 0, merged = 0, at_completion = 0;
    uint64_t requests = 0, from_pending = 0, claims = 0, completions = 0, lost = 0, bad_forward = 0;
    void tick(Vvexii_axi *t) {
        St cur{(bool)GW(ip), (bool)GW(waitCompletion), (bool)GW(pending)};
        bool src = (g_edge_now >> 3) & 1;          // source 3 as sampled at this edge
        if (src && !prev_src) {
            rises++;
            if (!prev.wc) {
                free_++;                             // must become a request now
                if (!(cur.ip && cur.wc)) { lost++; TBLOG("plic gw3: LOST edge (gateway free) ip=%d wc=%d", cur.ip, cur.wc); }
            } else {
                if (prev.pend) merged++;             // second edge in one window
                else if (prev.ip) queued++;          // request not claimed yet
                else in_service++;                   // between claim and complete
                if (!prev.ip && cur.wc == false) at_completion++;
                if (!cur.pend) { lost++; TBLOG("plic gw3: LOST edge (gateway busy) ip=%d wc=%d pend=%d", cur.ip, cur.wc, cur.pend); }
            }
        }
        if (cur.ip && !prev.ip) requests++;
        if (prev.ip && !cur.ip) claims++;
        if (prev.wc && !cur.wc) completions++;
        // a pending edge must be forwarded in the first cycle the gateway is free
        if (prev.pend && !prev.wc) {
            from_pending++;
            if (!(cur.ip && cur.wc && !cur.pend)) { bad_forward++; TBLOG("plic gw3: pending edge not forwarded"); }
        }
        prev = cur;
        prev_src = src;
    }
    void summary() {
        if (!rises) return;
        TBLOG("plic gw3: rising edges=%llu (gateway free=%llu, request not claimed=%llu, claim..complete=%llu, "
              "in the completion cycle=%llu, merged into pending=%llu) requests=%llu (from pending=%llu) claims=%llu "
              "completions=%llu lost=%llu bad_forward=%llu",
              (unsigned long long)rises, (unsigned long long)free_, (unsigned long long)queued,
              (unsigned long long)in_service, (unsigned long long)at_completion, (unsigned long long)merged,
              (unsigned long long)requests, (unsigned long long)from_pending, (unsigned long long)claims,
              (unsigned long long)completions, (unsigned long long)lost, (unsigned long long)bad_forward);
    }
};
#undef GW
#endif

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
int main(int argc, char **argv)
{
    g_argc = argc; g_argv = argv;
    Verilated::commandArgs(argc, argv);

    std::string s;
    if (!parg_str("rom", s)) { fprintf(stderr, "usage: %s +rom=<file> [...]\n", argv[0]); return 1; }
    {
        std::vector<uint8_t> img;
        if (s.size() > 4 && s.substr(s.size() - 4) == ".mem") {
            std::ifstream f(s);
            if (!f) { TBLOG("cannot open %s", s.c_str()); return 1; }
            std::string line;
            while (std::getline(f, line)) {
                if (line.empty() || line[0] == '@' || line[0] == '/') continue;
                uint32_t w = strtoul(line.c_str(), nullptr, 16);
                for (int i = 0; i < 4; i++) img.push_back(w >> (8 * i));
            }
        } else {
            img = read_file(s);
        }
        if (img.size() > ROM_SIZE) { TBLOG("ROM image too big (%zu)", img.size()); return 1; }
        std::copy(img.begin(), img.end(), g_rom.begin());
        TBLOG("ROM %s (%zu bytes)", s.c_str(), img.size());
    }

    PBus pbus; MBus mbus;
    if (parg_flag("jitter")) {
        g_jitter = true;
        uint32_t seed = (uint32_t)parg_u64("jitter", 1);
        g_rng.seed(seed ? seed : 1);
        TBLOG("AXI jitter enabled (seed %u)", seed ? seed : 1);
    }
    pbus.lat = (int)parg_u64("io_lat", 2);
    pbus.aw_mode = (int)parg_u64("p_aw_mode", 0);
    mbus.lat = (int)parg_u64("mem_lat", 12);
    mbus.aw_mode = (int)parg_u64("m_aw_mode", 0);
    mbus.w_needs_aw = parg_flag("m_w_needs_aw");
    mbus.r_ooo = parg_flag("m_r_ooo");
    TBLOG("pBus: latency %d, AW mode %d | mBus: latency %d, AW mode %d (%s), W needs AW %d, out-of-order R %d",
          pbus.lat, pbus.aw_mode, mbus.lat, mbus.aw_mode,
          mbus.aw_mode == 0 ? "independent" : mbus.aw_mode == 1 ? "AWREADY after the first W beat" : "AWREADY after WLAST",
          (int)mbus.w_needs_aw, (int)mbus.r_ooo);
    g_bus_log = parg_u64("bus_log", 0);
    int ifetch_id = (int)parg_u64("ifetch_id", 0);

    if (parg_str("rx", s)) {
        g_rx.data = read_file(s);
        const std::string rx_name = s;
        g_rx.proto = parg_flag("rx_proto");
        // like tools/uart_load.py: send the header only after the complete
        // prompt line (the ROM is idle and silent from then on)
        if (!parg_str("rx_after", g_rx.after) && g_rx.proto) g_rx.after = "Waiting for image on UART (h = help)\r\n";
        { std::string t; g_rx.auto_rate = !parg_str("rx_cycles", t); }
        g_rx.cycles = parg_u64("rx_cycles", 1);
        g_rx.send_rest = parg_flag("rx_send_rest");
        if (parg_str("rx_oe_at", s)) { size_t c = s.find(':'); g_rx.oe_frame = atoi(s.substr(0, c).c_str()); g_rx.oe_byte = strtoul(s.substr(c + 1).c_str(), nullptr, 0); }
        if (g_rx.auto_rate) TBLOG("RX %s (%zu bytes, %s, cycles/byte from the UART line settings)",
                                  rx_name.c_str(), g_rx.data.size(), g_rx.proto ? "host protocol" : "raw stream");
        else TBLOG("RX %s (%zu bytes, %s, %llu cycles/byte)", rx_name.c_str(), g_rx.data.size(),
                   g_rx.proto ? "host protocol" : "raw stream", (unsigned long long)g_rx.cycles);
    }
    g_uart.tx_cycles = parg_u64("tx_cycles", 1760);
    g_u16.tx_cycles = parg_u64("tx_cycles", 0);
    g_use16550 = parg_flag("uart16550");
    g_rom_text_end = (uint32_t)parg_u64("rom_text_end", 0);
    TBLOG("UART at 0x%08x: %s", UART_BASE, g_use16550 ? "AXI UART16550 (regs at +0x1000, stride 4, level irq)"
                                                       : "AXI UART-Lite (pulse irq)");
    g_echo = !parg_flag("quiet");
    if (parg_str("txlog", s)) g_txlog = fopen(s.c_str(), "w");
    g_gpio.sw = (uint32_t)parg_u64("sw", 0);
    g_srst_delay = parg_u64("srst_delay", 10);
    g_srst_hold = parg_u64("srst_hold", 2000);
    const bool srst_keep_ddr = parg_flag("srst_keep_ddr");
    const unsigned srst_max = (unsigned)parg_u64("srst_max", 4);
    if (g_gpio.sw) TBLOG("GPIO switches sw[3:0]=0x%x", g_gpio.sw & 0xF);
    g_qspi_absent = parg_flag("qspi_absent");
    g_qspi.byte_cycles = parg_u64("qspi_byte_cycles", 32);
    g_qspi_axi_cycles = parg_u64("qspi_axi_cycles", 8);
    g_qspi.bits = (int)parg_u64("qspi_bits", 32);
    if (g_qspi.bits != 8 && g_qspi.bits != 32) { TBLOG("+qspi_bits must be 8 or 32"); return 1; }
    g_qspi.startup_lost_clocks = parg_u64("qspi_startup_lost", 0);
    TBLOG("QSPI model: %d-bit transfers, %llu cycles/byte (SCK ratio %llu), +%llu AXI cycles, STARTUPE2 lost clocks %llu",
          g_qspi.bits, (unsigned long long)g_qspi.byte_cycles, (unsigned long long)(g_qspi.byte_cycles / 8),
          (unsigned long long)g_qspi_axi_cycles, (unsigned long long)g_qspi.startup_lost_clocks);
    if (parg_str("qspi_img", s)) {
        uint32_t off = (uint32_t)parg_u64("qspi_off", 0x400000);
        if (!g_qspi.flash.load(read_file(s), off)) { TBLOG("QSPI image does not fit"); return 1; }
        TBLOG("QSPI flash: %s -> 0x%06x", s.c_str(), off);
    }
    if (g_qspi_absent) TBLOG("QSPI: controller absent, 0x%08x answers DECERR", QSPI_BASE);

    uint64_t max_cycles = parg_u64("max_cycles", 50000000);
    uint64_t post_cycles = parg_u64("post_cycles", 2000);
    std::vector<std::string> expects = parg_all("expect");
    std::vector<std::string> fail_on = parg_all("fail_on");
    // +check_mem is repeatable (one region per segment of a segmented image)
    std::vector<std::pair<uint32_t, std::vector<uint8_t>>> chk;
    bool chk_on = false, chk_done = false, chk_fail = false;
    for (auto &cm : parg_all("check_mem")) {
        size_t c = cm.find(':');
        if (c == std::string::npos) { TBLOG("+check_mem=<addr>:<file> expected"); return 1; }
        chk.push_back({(uint32_t)strtoul(cm.substr(0, c).c_str(), nullptr, 0), read_file(cm.substr(c + 1))});
        chk_on = true;
    }

    for (auto &dl : parg_all("ddr_load")) {
        size_t c = dl.find(':');
        if (c == std::string::npos) { TBLOG("+ddr_load=<addr>:<file> expected"); return 1; }
        uint32_t a = strtoul(dl.substr(0, c).c_str(), nullptr, 0);
        std::vector<uint8_t> img = read_file(dl.substr(c + 1));
        if (!in_ddr(a) || img.size() > DDR_SIZE - (a - DDR_BASE)) { TBLOG("ddr_load: image outside the DDR"); return 1; }
        for (size_t k = 0; k < img.size(); k++) g_ddr.wr8(a - DDR_BASE + (uint32_t)k, img[k]);
        TBLOG("ddr_load: %s (%zu bytes) -> 0x%08x (DDR model, before reset)", dl.substr(c + 1).c_str(), img.size(), a);
    }

    auto top = std::make_unique<Vvexii_axi>();
#ifdef VEXII_PROBE
    Probe probe;
    probe.init();
    PlicEdgeMon plic_edge_mon;
#endif
    std::unique_ptr<VerilatedFstC> tfp;
    uint64_t trace_start = parg_u64("trace_start", 0);
    if (parg_str("trace", s)) {
        Verilated::traceEverOn(true);
        tfp.reset(new VerilatedFstC);
        top->trace(tfp.get(), 99);
        tfp->open(s.c_str());
        TBLOG("FST trace %s from cycle %llu", s.c_str(), (unsigned long long)trace_start);
    }
    uint64_t tstamp = 0;
    auto dump = [&]() { if (tfp && g_cycle >= trace_start) tfp->dump(tstamp); tstamp += 6154; };

    top->aclk = 0;
    top->aresetn = 0;
    top->irq = 0;
    top->irq_edge = 0;
    pbus.drive(top.get()); mbus.drive(top.get());
    top->eval();

    size_t exp_idx = 0, exp_cursor = 0;
    int64_t pass_at = -1;
    bool fail = false;
    const char *why = "";
    uint64_t first_ifetch = 0;
    bool tx_end_done = false;
    std::string tx_end;
    if (parg_str("tx_end", tx_end)) { std::string t; for (size_t i = 0; i < tx_end.size(); i++) { if (tx_end[i] == '\\' && i + 1 < tx_end.size()) { char c = tx_end[++i]; t.push_back(c == 'n' ? '\n' : c == 'r' ? '\r' : c); } else t.push_back(tx_end[i]); } tx_end = t; }
    auto t0 = std::chrono::steady_clock::now();

    for (g_cycle = 0; ; g_cycle++) {
        if (g_cycle == 10) top->aresetn = 1;
        if (g_srst_start_at && g_cycle >= g_srst_start_at) {
            // E10.3 SoC reset (model of the arty_vexii.v soft reset)
            g_srst_start_at = 0;
            g_soc_resets++;
            top->aresetn = 0;
            g_srst_release_at = g_cycle + (g_srst_hold ? g_srst_hold : 1);
            size_t lost = g_use16550 ? g_u16.soc_reset() : g_uart.soc_reset();
            size_t pb = pbus.soc_reset(), mb = mbus.soc_reset();
            g_gpio.soc_reset();
            g_qspi.reset();
            g_irq_level = 0; g_edge_req = 0; g_edge_level = 0; g_edge_sched_at = 0;
            if (!srst_keep_ddr) g_ddr.pages.clear();
            TBLOG("SoC reset #%u: aresetn=0 for %llu cycles; UART TX characters lost: %zu; dropped pBus/mBus "
                  "transactions: %zu/%zu; GPIO, UART, QSPI reset; DDR model %s",
                  g_soc_resets, (unsigned long long)g_srst_hold, lost, pb, mb,
                  srst_keep_ddr ? "kept" : "cleared (0xCC)");
            first_ifetch = 0;
            tx_end_done = false;
            if (g_soc_resets > srst_max) { fail = true; why = "too many SoC resets (+srst_max)"; break; }
        }
        if (g_srst_release_at && g_cycle >= g_srst_release_at) {
            g_srst_release_at = 0;
            top->aresetn = 1;
            TBLOG("SoC reset #%u released: CPU restarts from the reset vector", g_soc_resets);
        }
        // ---- before the rising edge: slave outputs, settle, sample ----
        pbus.drive(top.get());
        mbus.drive(top.get());
        top->irq = ((g_use16550 ? g_u16.irq : g_uart.intr) ? 1u : 0u) | (g_irq_level >> 1);   // port bit 0 = irq[1]
        {   // irq_edge: pulses are consumed here, so each one is exactly one cycle wide
            uint32_t pulse = g_edge_req;
            g_edge_req = 0;
            if (g_edge_sched_at && g_cycle >= g_edge_sched_at) {
                pulse |= g_edge_sched_mask;
                g_edge_sched_last = g_cycle;
                g_edge_sched_at = 0;
            }
            if (pulse) {
                g_edge_pulses++;
                TBLOG("irq_edge pulse 0x%08x at cycle %llu", pulse, (unsigned long long)g_cycle);
            }
            g_edge_now = pulse | g_edge_level;
            top->irq_edge = g_edge_now >> 1;   // port bit 0 = irq_edge[1]
        }
        top->eval();
        dump();
        if (top->aresetn) {
            pbus.sample(top.get());
            mbus.sample(top.get(), first_ifetch, ifetch_id);
        }
        // ---- rising edge ----
        top->aclk = 1;
        top->eval();
        dump();
        pbus.age();
        mbus.age();
        if (g_use16550) g_u16.tick(); else g_uart.tick();
        g_qspi.tick();
        g_rx.tick();
#ifdef VEXII_PROBE
        if (top->aresetn) { probe.tick(top.get()); plic_edge_mon.tick(top.get()); }
#endif
        top->aclk = 0;

        if (!tx_end_done && first_ifetch) {
            tx_end_done = true;
            if (g_soc_resets) TBLOG("(boot %u after SoC reset #%u)", g_soc_resets + 1, g_soc_resets);
            bool busy = g_use16550 ? (!g_u16.txf.empty() || g_u16.tx_shift >= 0) : (!g_uart.txf.empty() || g_uart.tx_shift >= 0);
            std::string tail = g_con.substr(g_con.size() > 40 ? g_con.size() - 40 : 0);
            for (auto &c : tail) if (c == '\r' || c == '\n') c = '|';
            TBLOG("first instruction fetch from DDR: UART TX %s, console ends with \"%s\"", busy ? "BUSY" : "idle (TEMT)", tail.c_str());
            if (!tx_end.empty()) {
                bool ok = !busy && g_con.size() >= tx_end.size() && g_con.compare(g_con.size() - tx_end.size(), tx_end.size(), tx_end) == 0;
                if (!ok) { fail = true; why = "TX not drained before the jump"; }
                else TBLOG("tx_end: last character left the UART before the jump");
            }
        }
        if (chk_on && !chk_done && first_ifetch) {
            chk_done = true;
            size_t nbad = 0;
            for (auto &r : chk) {
                const uint32_t chk_addr = r.first;
                const std::vector<uint8_t> &chk_data = r.second;
                size_t bad = 0, first = (size_t)-1;
                for (size_t k = 0; k < chk_data.size(); k++)
                    if (g_ddr.rd8(chk_addr - DDR_BASE + k) != chk_data[k]) { if (first == (size_t)-1) first = k; bad++; }
                if (bad) { nbad++; chk_fail = true; TBLOG("check_mem: MISMATCH %zu bytes in the region @0x%08x, first at 0x%08zx",
                                                        bad, chk_addr, chk_addr + first); }
                else TBLOG("check_mem: region @0x%08x + %zu bytes OK", chk_addr, chk_data.size());
            }
            if (!nbad) {
                if (chk.size() == 1)
                    TBLOG("check_mem: DDR model holds the image (%zu bytes @0x%08x) at the first instruction fetch from DDR",
                          chk[0].second.size(), chk[0].first);
                else
                    TBLOG("check_mem: DDR model holds the image (all %zu regions) at the first instruction fetch from DDR", chk.size());
            }
        }
        while (exp_idx < expects.size()) {
            size_t p = g_con.find(expects[exp_idx], exp_cursor);
            if (p == std::string::npos) break;
            TBLOG("expect[%zu] seen: \"%s\"", exp_idx, expects[exp_idx].c_str());
            exp_cursor = p + expects[exp_idx].size();
            exp_idx++;
            if (exp_idx == expects.size()) pass_at = g_cycle + post_cycles;
        }
        for (auto &f : fail_on)
            if (g_con.find(f) != std::string::npos) { fail = true; why = "fail_on text seen"; TBLOG("fail_on \"%s\" seen", f.c_str()); }
        if (chk_fail) { fail = true; why = "check_mem mismatch"; }
        if (fail || g_finish) break;
        if (pass_at >= 0 && g_cycle >= (uint64_t)pass_at) break;
        if (g_cycle >= max_cycles) { fail = true; why = "timeout (max_cycles)"; break; }
    }

    double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    TBLOG("cycles=%llu wall=%.1f s (%.0f kHz)", (unsigned long long)g_cycle, secs, g_cycle / secs / 1e3);
    TBLOG("pBus: reads=%llu writes=%llu (ROM/BRAM writes=%llu) W-before-AW=%llu DECERR=%llu",
          (unsigned long long)pbus.reads, (unsigned long long)pbus.writes, (unsigned long long)g_rom_writes,
          (unsigned long long)pbus.w_before_aw, (unsigned long long)g_p_decerr);
    TBLOG("mBus: AR=%llu AW=%llu W-before-AW bursts=%llu AW-after-WLAST=%llu out-of-order R bursts=%llu max outstanding R=%zu DECERR=%llu IDs seen=0x%llx",
          (unsigned long long)mbus.reads, (unsigned long long)mbus.writes, (unsigned long long)mbus.w_before_aw,
          (unsigned long long)mbus.aw_after_wlast, (unsigned long long)mbus.ooo, mbus.max_rq, (unsigned long long)mbus.decerr,
          (unsigned long long)mbus.ids_seen);
    TBLOG("UART: tx=%zu rx_pops=%llu rx_overruns=%llu tx_drops=%llu irq_pulses=%llu rx_empty_reads=%llu",
          g_con.size(), (unsigned long long)g_uart.pops, (unsigned long long)g_uart.rx_overruns,
          (unsigned long long)g_uart.tx_drops, (unsigned long long)g_uart.irq_pulses,
          (unsigned long long)g_uart.err_rd_empty);
    if (g_use16550)
        TBLOG("UART16550: rx_pops=%llu rx_overruns=%llu irq_rises=%llu IER=0x%02x LCR=0x%02x FCR=0x%02x",
              (unsigned long long)g_u16.pops, (unsigned long long)g_u16.rx_overruns,
              (unsigned long long)g_u16.irq_rises, g_u16.ier, g_u16.lcr, g_u16.fcr);
    if (g_use16550 && g_u16.tx_chars)
        TBLOG("UART16550 line: TX %llu chars at %llu..%llu cycles/char", (unsigned long long)g_u16.tx_chars,
              (unsigned long long)g_u16.tx_min, (unsigned long long)g_u16.tx_max);
    if (g_rx.pos && g_rx.rate_max)
        TBLOG("UART host RX: %zu bytes sent at %llu..%llu cycles/byte", g_rx.pos,
              (unsigned long long)g_rx.rate_min, (unsigned long long)g_rx.rate_max);
    if (g_u16.stat_pops > 1)
        TBLOG("UART payload RX: %llu bytes, %.1f cycles/byte avg, max gap %llu cycles, max RX FIFO fill %llu",
              (unsigned long long)g_u16.stat_pops,
              (double)(g_u16.last_pop - g_u16.first_pop) / (g_u16.stat_pops - 1),
              (unsigned long long)g_u16.max_gap, (unsigned long long)g_u16.max_fill);
    if (g_u16.stat_pops > 1) {
        double n = (double)g_u16.stat_pops;
        TBLOG("pBus per payload byte: AR %.2f (UART %.2f, ROM .text fetch %.2f, ROM data %.2f, other %.2f; "
              "ARPROT[2]=instr %.2f), AW %.2f [ROM .text end 0x%x]",
              g_win_ar / n, g_win_ar_uart / n, g_win_ar_text / n, g_win_ar_romdata / n, g_win_ar_other / n,
              g_win_ar_prot_i / n, g_win_aw / n, g_rom_text_end);
    }
    TBLOG("GPIO: led[3:1]=0x%x, DATA2 bit 3=%u, DATA2 reads=%llu writes=%llu; SoC resets=%u",
          g_gpio.data2 & 7, (g_gpio.data2 >> 3) & 1, (unsigned long long)g_gpio.rd2, (unsigned long long)g_gpio.wr2,
          g_soc_resets);
    TBLOG("QSPI window 0x%08x: pBus reads=%llu writes=%llu (controller %s)", QSPI_BASE,
          (unsigned long long)g_qspi_win_rd, (unsigned long long)g_qspi_win_wr, g_qspi_absent ? "absent" : "present");
    if (!g_qspi_absent && (g_qspi_win_rd || g_qspi_win_wr)) {
        TBLOG("QSPI: %s", g_qspi.summary().c_str());
        TBLOG("QSPI: SS0 asserted without shifting=%llu cycles, garbled commands=%llu, rx_overruns=%llu tx_drops=%llu "
              "drr_empty_reads=%llu, SS0 at the end=%s",
              (unsigned long long)g_qspi.ss_idle, (unsigned long long)g_qspi.flash.garbled_cmds,
              (unsigned long long)g_qspi.rx_overruns, (unsigned long long)g_qspi.tx_drops,
              (unsigned long long)g_qspi.drr_empty_reads, g_qspi.flash.selected ? "asserted" : "released");
        if (g_qspi.flash.rd_big_cmds)
            TBLOG("QSPI READ data phase: %llu commands >= 1 KB, %.2f cycles/word avg; largest %llu bytes, "
                  "%.2f cycles/word",
                  (unsigned long long)g_qspi.flash.rd_big_cmds,
                  (double)g_qspi.flash.rd_big_span / (double)g_qspi.flash.rd_big_words,
                  (unsigned long long)g_qspi.flash.rd_max_bytes,
                  g_qspi.flash.rd_max_bytes >= 8 ? (double)g_qspi.flash.rd_max_span / (double)(g_qspi.flash.rd_max_bytes / 4 - 1) : 0.0);
    }
#ifdef VEXII_PROBE
    probe.summary();
    plic_edge_mon.summary();
#endif
    TBLOG("AXI protocol violations by the masters: %llu", (unsigned long long)g_axi_viol);
    if (fail) {
        TBLOG("state: pBus r=%zu aw=%zu w=%zu b=%zu | mBus rq=%zu awq=%zu wq=%zu bq=%zu",
              pbus.r.size(), pbus.aw.size(), pbus.w.size(), pbus.b.size(),
              mbus.rq.size(), mbus.awq.size(), mbus.wq.size(), mbus.bq.size());
        TBLOG("state: pBus arvalid=%d awvalid=%d wvalid=%d rready=%d bready=%d araddr=0x%08x awaddr=0x%08x",
              top->m_axi_periph_arvalid, top->m_axi_periph_awvalid, top->m_axi_periph_wvalid,
              top->m_axi_periph_rready, top->m_axi_periph_bready, top->m_axi_periph_araddr, top->m_axi_periph_awaddr);
        TBLOG("state: mBus arvalid=%d awvalid=%d wvalid=%d rready=%d bready=%d araddr=0x%08x awaddr=0x%08x",
              top->m_axi_mem_arvalid, top->m_axi_mem_awvalid, top->m_axi_mem_wvalid,
              top->m_axi_mem_rready, top->m_axi_mem_bready, top->m_axi_mem_araddr, top->m_axi_mem_awaddr);
    }
    if (g_axi_viol && !fail) { fail = true; why = "AXI protocol violation"; }
    if (chk_on && !chk_done && !fail) { fail = true; why = "check_mem: no instruction fetch from DDR"; }
    if (g_finish && g_finish_code != 0 && !fail) { fail = true; why = "simctl exit code != 0"; }
    if (!fail && !g_finish && exp_idx < expects.size()) { fail = true; why = "not all expects seen"; }
    if (!fail && !g_finish && expects.empty()) { fail = true; why = "no pass condition"; }
    if (exp_idx < expects.size()) TBLOG("missing expect[%zu]: \"%s\"", exp_idx, expects[exp_idx].c_str());

    if (tfp) tfp->close();
    top->final();
    if (g_txlog) fclose(g_txlog);
    fflush(stdout);
    if (fail) { TBLOG("RESULT: FAIL (%s)", why); return 1; }
    TBLOG("RESULT: PASS");
    return 0;
}
