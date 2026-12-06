// tb_liteeth.cpp - Verilator testbench of the LiteEth IP wrapper liteeth_axi
// (hw/ip/liteeth/src/liteeth_axi.v + rtl/liteeth_core.v), step E9.2.
//
// Clocks (independent event scheduler, times in ps):
//   aclk        12.308 ns (81.25 MHz MIG ui_clk)
//   mii_tx_clk  40 ns (25 MHz), ratio to aclk 3.2499.. (not an integer)
//   mii_rx_clk  40 ns + rx_ppm offset, own phase (asynchronous to both)
// Models:
//   - AXI4-Lite master with optional random delays of AWVALID/WVALID and
//     random BREADY/RREADY backpressure (+jitter=1); checks that BVALID /
//     RVALID with their payload stay stable until the handshake and that
//     no access hangs (timeout).
//   - MII TX monitor (samples TXD/TX_EN at the rising edge of TX_CLK) and
//     MII RX driver (drives RXD/RX_DV at the falling edge of RX_CLK). In
//     loopback mode the TX nibbles are forwarded cut-through into the RX
//     queue (optionally with one corrupted nibble).
// Plusargs: +seed=N +jitter=0|1 +rx_ppm=N +trace=<file.fst> +verbose
// Exit code 0 and "RESULT: PASS" when all checks pass.

#include <verilated.h>
#include <verilated_fst_c.h>
#include "Vliteeth_axi.h"

#include <algorithm>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <functional>
#include <random>
#include <string>
#include <vector>

// ---------------------------------------------------------------------------
// Address map of the 64 KiB window (doc/E9.1.md section 4)
// ---------------------------------------------------------------------------
enum : uint32_t {
    PHY_CRG_RESET = 0x0800, PHY_MDIO_W = 0x0804, PHY_MDIO_R = 0x0808,
    MAC = 0x1000,
    W_SLOT = MAC + 0x00, W_LENGTH = MAC + 0x04, W_ERRORS = MAC + 0x08,
    W_EV_STATUS = MAC + 0x0C, W_EV_PENDING = MAC + 0x10, W_EV_ENABLE = MAC + 0x14,
    R_START = MAC + 0x18, R_READY = MAC + 0x1C, R_LEVEL = MAC + 0x20,
    R_SLOT = MAC + 0x24, R_LENGTH = MAC + 0x28, R_EV_STATUS = MAC + 0x2C,
    R_EV_PENDING = MAC + 0x30, R_EV_ENABLE = MAC + 0x34,
    PREAMBLE_CRC = MAC + 0x38, PREAMBLE_ERRORS = MAC + 0x3C, CRC_ERRORS = MAC + 0x40,
    RX_BUF = 0x8000, TX_BUF = 0xA000, SLOT_SIZE = 0x800,
};
static const int NRX = 4, NTX = 2;
static const int OKAY = 0, SLVERR = 2; // SLVERR unused (D3)

// ---------------------------------------------------------------------------
// Simulation state
// ---------------------------------------------------------------------------
static Vliteeth_axi *top;
static VerilatedFstC *tfp = nullptr;
static uint64_t now_ps = 0;
static const uint64_t A_HALF = 6154;   // 12.308 ns
static const uint64_t TX_HALF = 20000; // 40 ns
static uint64_t rx_half = 20000;
static uint64_t next_a = A_HALF, next_tx = 3100, next_rx = 11700;
static uint64_t acycle = 0; // aclk rising edges
static int errors = 0, checks = 0;
static std::mt19937 rng;
static int jitter = 0;
static bool verbose = false;
static std::string waive;          // +waive=<id>[,<id>..] (see defect() below)
static int known = 0;
static const char *fail_as = nullptr; // checks inside a region of a known defect
static bool waived(const char *id) { return ("," + waive + ",").find(std::string(",") + id + ",") != std::string::npos; }
// Known defects (hw/ip/liteeth/doc/E9.1.md, section 12) that can be waived with +waive=<id>[,<id>..]
// to run the remaining checks as a regression; a waived violation prints
// "KNOWN <id>" instead of FAIL:
//   ifg       TX inter frame gap below 96 bit times (24 MII clocks)
//   crc       RX frames with a bad FCS are not detected / are delivered
//   preamble  preamble_errors counts good frames
//   crgfifo   crg_reset (eth_tx/eth_rx reset only) desynchronises the CDC FIFOs
//             (accepted: crg_reset is not used by the software)
// Unmapped addresses (bus timeout after 1024 cycles) answer OKAY with
// 0xffffffff (accepted LiteX behaviour, E9.2 D3); checked strictly.
static void defect(const char *id, bool ok, const char *fmt, ...) {
    checks++;
    if (ok) return;
    va_list ap;
    va_start(ap, fmt);
    bool w = waived(id);
    if (w) { known++; printf("KNOWN %s [cycle %llu]: ", id, (unsigned long long)acycle); }
    else { errors++; printf("FAIL [%s] [cycle %llu]: ", id, (unsigned long long)acycle); }
    vprintf(fmt, ap);
    printf("\n");
    va_end(ap);
}
// release every frame waiting in the RX status FIFO (resync after a defect)
static void drain_rx(const char *what);
static const uint64_t AXI_TIMEOUT = 5000;

static void fail(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    if (fail_as && waived(fail_as)) {
        known++;
        printf("KNOWN %s [cycle %llu]: ", fail_as, (unsigned long long)acycle);
    } else {
        errors++;
        if (fail_as) printf("FAIL [%s] [cycle %llu]: ", fail_as, (unsigned long long)acycle);
        else printf("FAIL [cycle %llu]: ", (unsigned long long)acycle);
    }
    vprintf(fmt, ap);
    printf("\n");
    va_end(ap);
}
#define CHECK(cond, ...) do { checks++; if (!(cond)) fail(__VA_ARGS__); } while (0)
#define INFO(...) do { printf("INFO "); printf(__VA_ARGS__); printf("\n"); } while (0)

static uint32_t crc32(const uint8_t *p, size_t n) {
    uint32_t c = 0xFFFFFFFFu;
    for (size_t i = 0; i < n; i++) {
        c ^= p[i];
        for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & -(c & 1u));
    }
    return ~c;
}

// ---------------------------------------------------------------------------
// MII models
// ---------------------------------------------------------------------------
struct Nib { bool dv; uint8_t d; bool sof; };

struct RxDrv {
    std::deque<Nib> q;
    bool in_frame = false;
    bool src_open = false;   // loopback: TX frame still being forwarded
    uint64_t frames_started = 0;
} rxd;

struct TxMon {
    std::vector<uint8_t> nib;
    bool in = false;
    uint64_t clk = 0, last_end = 0;
    std::deque<std::vector<uint8_t>> frames; // wire bytes incl. preamble / FCS
    std::vector<uint64_t> gaps;              // TX_EN low clocks between frames
    uint64_t nframes = 0;
    bool loopback = false;
    long corrupt_nib = -1;                   // nibble index to invert (loopback)
} txm;

static void rx_push_idle(int n) { for (int i = 0; i < n; i++) rxd.q.push_back({false, 0, false}); }

// Direct injection of one frame (wire bytes) followed by the inter frame gap
static void rx_push_frame(const std::vector<uint8_t> &w) {
    for (size_t i = 0; i < w.size(); i++) {
        rxd.q.push_back({true, (uint8_t)(w[i] & 0xF), i == 0});
        rxd.q.push_back({true, (uint8_t)(w[i] >> 4), false});
    }
    rx_push_idle(24);
}

static void txmon_sample() { // before the rising edge of mii_tx_clk
    txm.clk++;
    // the PHY ignores TX_EN while it is held in reset (phy_rst_n = 0);
    // mii_tx_en has no initial value in the netlist (X until the eth_tx reset)
    bool en = top->mii_tx_en && top->phy_rst_n;
    uint8_t d = top->mii_txd & 0xF;
    if (en) {
        if (!txm.in) {
            txm.in = true;
            txm.nib.clear();
            if (txm.nframes) txm.gaps.push_back(txm.clk - txm.last_end);
            if (txm.loopback) rxd.src_open = true;
        }
        if (txm.loopback) {
            uint8_t v = d;
            if ((long)txm.nib.size() == txm.corrupt_nib) v ^= 0x8;
            rxd.q.push_back({true, v, txm.nib.empty()});
        }
        txm.nib.push_back(d);
    } else if (txm.in) {
        txm.in = false;
        txm.last_end = txm.clk;
        txm.nframes++;
        if (txm.nib.size() & 1) fail("TX frame with odd nibble count %zu", txm.nib.size());
        std::vector<uint8_t> b(txm.nib.size() / 2);
        for (size_t i = 0; i < b.size(); i++) b[i] = txm.nib[2 * i] | (txm.nib[2 * i + 1] << 4);
        txm.frames.push_back(b);
        if (txm.loopback) { rx_push_idle(24); rxd.src_open = false; txm.corrupt_nib = -1; }
    }
}

static void rxdrv_drive() { // at the falling edge of mii_rx_clk
    if (!rxd.in_frame) {
        // elastic start: a forwarded frame starts with 8 nibbles buffered
        if (!rxd.q.empty() && rxd.q.front().dv && rxd.src_open && rxd.q.size() < 8) {
            top->mii_rx_dv = 0; top->mii_rxd = 0; return;
        }
    }
    if (rxd.q.empty()) {
        if (rxd.in_frame) fail("MII RX underrun inside a frame");
        rxd.in_frame = false;
        top->mii_rx_dv = 0; top->mii_rxd = 0;
        return;
    }
    Nib n = rxd.q.front(); rxd.q.pop_front();
    if (n.sof) rxd.frames_started++;
    rxd.in_frame = n.dv;
    top->mii_rx_dv = n.dv; top->mii_rxd = n.d;
}

// ---------------------------------------------------------------------------
// Scheduler
// ---------------------------------------------------------------------------
static bool step_event() {
    uint64_t t = std::min({next_a, next_tx, next_rx});
    now_ps = t;
    bool arise = false;
    if (next_tx == t) {
        bool v = !top->mii_tx_clk;
        if (v) txmon_sample();
        top->mii_tx_clk = v; next_tx += TX_HALF;
    }
    if (next_rx == t) {
        bool v = !top->mii_rx_clk;
        if (!v) rxdrv_drive();
        top->mii_rx_clk = v; next_rx += rx_half;
    }
    if (next_a == t) {
        top->aclk = !top->aclk;
        if (top->aclk) { arise = true; acycle++; }
        next_a += A_HALF;
    }
    top->eval();
    if (tfp) tfp->dump(now_ps);
    return arise;
}
static void posedge() { while (!step_event()) {} }
static void cycles(uint64_t n) { for (uint64_t i = 0; i < n; i++) posedge(); }
static int jit(int max) { return jitter ? (int)(rng() % (max + 1)) : 0; }

// ---------------------------------------------------------------------------
// AXI4-Lite master
// ---------------------------------------------------------------------------
static uint64_t last_lat = 0;

static int axi_write(uint32_t addr, uint32_t data, uint32_t strb = 0xF) {
    int daw = jit(3), dw = jit(3);
    bool awd = false, wd = false;
    uint64_t c = 0;
    top->s_axi_awaddr = addr; top->s_axi_wdata = data; top->s_axi_wstrb = strb;
    while (!(awd && wd)) {
        top->s_axi_awvalid = !awd && (int)c >= daw;
        top->s_axi_wvalid = !wd && (int)c >= dw;
        top->s_axi_bready = jitter ? (rng() & 1) : 1;
        top->eval();
        if (top->s_axi_bvalid) fail("BVALID before the AW and W handshakes (addr 0x%04x)", addr);
        bool aw = top->s_axi_awvalid && top->s_axi_awready;
        bool w = top->s_axi_wvalid && top->s_axi_wready;
        posedge(); c++;
        awd |= aw; wd |= w;
        if (c > AXI_TIMEOUT) { fail("write 0x%04x: AW/W hang", addr); goto out; }
    }
    top->s_axi_awvalid = 0; top->s_axi_wvalid = 0;
    {
        bool seen = false; int r0 = 0;
        while (true) {
            top->s_axi_bready = jitter ? (rng() % 3 != 0) : 1;
            top->eval();
            if (top->s_axi_bvalid) {
                if (seen && top->s_axi_bresp != r0) fail("BRESP changed while BVALID (0x%04x)", addr);
                seen = true; r0 = top->s_axi_bresp;
            } else if (seen) fail("BVALID dropped without handshake (0x%04x)", addr);
            bool hs = top->s_axi_bvalid && top->s_axi_bready;
            int r = top->s_axi_bresp;
            posedge(); c++;
            if (hs) { top->s_axi_bready = 0; top->eval(); last_lat = c; return r; }
            if (c > AXI_TIMEOUT) { fail("write 0x%04x: B hang", addr); break; }
        }
    }
out:
    top->s_axi_awvalid = 0; top->s_axi_wvalid = 0; top->s_axi_bready = 0; top->eval();
    last_lat = c;
    return -1;
}

static int axi_read(uint32_t addr, uint32_t &data) {
    int dar = jit(3);
    uint64_t c = 0;
    bool ard = false;
    top->s_axi_araddr = addr;
    while (!ard) {
        top->s_axi_arvalid = (int)c >= dar;
        top->s_axi_rready = jitter ? (rng() & 1) : 1;
        top->eval();
        if (top->s_axi_rvalid) fail("RVALID before the AR handshake (0x%04x)", addr);
        bool hs = top->s_axi_arvalid && top->s_axi_arready;
        posedge(); c++;
        ard = hs;
        if (c > AXI_TIMEOUT) { fail("read 0x%04x: AR hang", addr); goto out; }
    }
    top->s_axi_arvalid = 0;
    {
        bool seen = false; uint32_t d0 = 0; int r0 = 0;
        while (true) {
            top->s_axi_rready = jitter ? (rng() % 3 != 0) : 1;
            top->eval();
            if (top->s_axi_rvalid) {
                if (seen && (top->s_axi_rdata != d0 || top->s_axi_rresp != r0))
                    fail("RDATA/RRESP changed while RVALID (0x%04x)", addr);
                seen = true; d0 = top->s_axi_rdata; r0 = top->s_axi_rresp;
            } else if (seen) fail("RVALID dropped without handshake (0x%04x)", addr);
            bool hs = top->s_axi_rvalid && top->s_axi_rready;
            uint32_t d = top->s_axi_rdata; int r = top->s_axi_rresp;
            posedge(); c++;
            if (hs) { top->s_axi_rready = 0; top->eval(); data = d; last_lat = c; return r; }
            if (c > AXI_TIMEOUT) { fail("read 0x%04x: R hang", addr); break; }
        }
    }
out:
    top->s_axi_arvalid = 0; top->s_axi_rready = 0; top->eval();
    last_lat = c;
    data = 0xDEADBEEF;
    return -1;
}

static uint32_t rd(uint32_t addr) {
    uint32_t d;
    int r = axi_read(addr, d);
    CHECK(r == OKAY, "read 0x%04x RRESP=%d", addr, r);
    return d;
}
static void wr(uint32_t addr, uint32_t d, uint32_t strb = 0xF) {
    int r = axi_write(addr, d, strb);
    CHECK(r == OKAY, "write 0x%04x BRESP=%d", addr, r);
}
static void expect_rd(uint32_t addr, uint32_t want, const char *what) {
    uint32_t d = rd(addr);
    CHECK(d == want, "%s (0x%04x): read 0x%08x, expected 0x%08x", what, addr, d, want);
}

static bool wait_for(const std::function<bool()> &cond, uint64_t max_cycles) {
    for (uint64_t i = 0; i < max_cycles; i++) {
        if (cond()) return true;
        posedge();
    }
    return cond();
}
// Poll a CSR (AXI traffic during MII activity) until (value & mask) == want
static bool poll(uint32_t addr, uint32_t mask, uint32_t want, uint64_t max_cycles) {
    uint64_t start = acycle;
    while (acycle - start < max_cycles) {
        if ((rd(addr) & mask) == want) return true;
        cycles(jit(20));
    }
    return false;
}
static void wait_rx_idle() {
    wait_for([] { return rxd.q.empty() && !txm.in; }, 400000);
    cycles(600);
}

// ---------------------------------------------------------------------------
// Frame helpers
// ---------------------------------------------------------------------------
static std::vector<uint8_t> rand_payload(size_t n, uint8_t tag) {
    std::vector<uint8_t> p(n);
    for (size_t i = 0; i < n; i++) p[i] = rng() & 0xFF;
    if (n > 12) { p[0] = 0x02; p[6] = 0x02; p[12] = 0x08; }
    if (n > 14) p[14] = tag;
    return p;
}
static std::vector<uint8_t> wire_frame(const std::vector<uint8_t> &payload, uint8_t sfd = 0xD5) {
    std::vector<uint8_t> w(7, 0x55);
    w.push_back(sfd);
    w.insert(w.end(), payload.begin(), payload.end());
    uint32_t c = crc32(payload.data(), payload.size());
    for (int i = 0; i < 4; i++) w.push_back((c >> (8 * i)) & 0xFF);
    return w;
}
static void write_tx_slot(int slot, const std::vector<uint8_t> &p) {
    for (size_t i = 0; i < p.size(); i += 4) {
        uint32_t w = 0;
        for (size_t k = 0; k < 4 && i + k < p.size(); k++) w |= (uint32_t)p[i + k] << (8 * k);
        wr(TX_BUF + slot * SLOT_SIZE + i, w);
    }
}
static std::vector<uint8_t> read_rx_slot(int slot, size_t n) {
    std::vector<uint8_t> b(n);
    for (size_t i = 0; i < n; i += 4) {
        uint32_t w = rd(RX_BUF + slot * SLOT_SIZE + i);
        for (size_t k = 0; k < 4 && i + k < n; k++) b[i + k] = (w >> (8 * k)) & 0xFF;
    }
    return b;
}
static size_t first_diff(const std::vector<uint8_t> &a, const std::vector<uint8_t> &b) {
    for (size_t i = 0; i < std::min(a.size(), b.size()); i++) if (a[i] != b[i]) return i;
    return a.size() == b.size() ? (size_t)-1 : std::min(a.size(), b.size());
}

// Wire check of one transmitted frame: preamble, SFD, data, padding, FCS
static void check_tx_wire(const std::vector<uint8_t> &w, const std::vector<uint8_t> &data) {
    size_t plen = std::max<size_t>(data.size(), 60);
    CHECK(w.size() == 8 + plen + 4, "TX wire length %zu, expected %zu (N=%zu)", w.size(), 8 + plen + 4, data.size());
    if (w.size() < 12) return;
    bool pre = true;
    for (int i = 0; i < 7; i++) pre &= w[i] == 0x55;
    CHECK(pre, "TX preamble is not 7 x 0x55 (N=%zu)", data.size());
    CHECK(w[7] == 0xD5, "TX SFD 0x%02x (N=%zu)", w[7], data.size());
    std::vector<uint8_t> pl(w.begin() + 8, w.end() - 4);
    std::vector<uint8_t> exp = data;
    exp.resize(plen, 0);
    size_t d = first_diff(pl, exp);
    CHECK(d == (size_t)-1, "TX payload differs at byte %zu (N=%zu)", d, data.size());
    uint32_t fcs = w[w.size() - 4] | w[w.size() - 3] << 8 | w[w.size() - 2] << 16 | (uint32_t)w[w.size() - 1] << 24;
    uint32_t c = crc32(pl.data(), pl.size());
    CHECK(fcs == c, "TX FCS 0x%08x, expected 0x%08x (N=%zu)", fcs, c, data.size());
}

// Receive one frame from the RX status FIFO, compare and release it
static int rx_expect(const std::vector<uint8_t> &exp, const char *what) {
    if (!poll(W_EV_STATUS, 1, 1, 200000)) { fail("%s: no RX frame (ev_status 0)", what); return -1; }
    int slot = rd(W_SLOT);
    uint32_t len = rd(W_LENGTH);
    CHECK(slot >= 0 && slot < NRX, "%s: writer_slot %d", what, slot);
    CHECK(len == exp.size(), "%s: writer_length %u, expected %zu", what, len, exp.size());
    std::vector<uint8_t> got = read_rx_slot(slot & 3, std::min<size_t>(len, exp.size()));
    size_t d = first_diff(got, std::vector<uint8_t>(exp.begin(), exp.begin() + got.size()));
    CHECK(d == (size_t)-1, "%s: RX data differs at byte %zu", what, d);
    CHECK((rd(W_EV_PENDING) & 1) == 1, "%s: writer ev_pending 0 with a frame", what);
    wr(W_EV_PENDING, 1);
    if (verbose) INFO("%s: slot %d length %u (crc_errors %u preamble_errors %u writer_errors %u)", what, slot, len,
                      rd(CRC_ERRORS), rd(PREAMBLE_ERRORS), rd(W_ERRORS));
    return slot;
}

static void drain_rx(const char *what) {
    for (int i = 0; i < NRX + 1 && (rd(W_EV_STATUS) & 1); i++) {
        INFO("%s: releasing slot %u length %u", what, rd(W_SLOT), rd(W_LENGTH));
        wr(W_EV_PENDING, 1);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------
static void test_reset() {
    INFO("== reset / phy_rst_n");
    top->aresetn = 0;
    bool low = true;
    for (int i = 0; i < 32; i++) { posedge(); low &= !top->phy_rst_n; }
    CHECK(low, "phy_rst_n not low during aresetn = 0");
    CHECK(!top->irq, "irq high in reset");
    CHECK(!top->s_axi_bvalid && !top->s_axi_rvalid, "B/R valid in reset");
    top->aresetn = 1; top->eval();
    // count aclk edges from the first edge that samples aresetn = 1
    uint64_t n = 0;
    while (!top->phy_rst_n && n < 2000) { posedge(); n++; }
    INFO("phy_rst_n high %llu aclk cycles after the aresetn release (first sampling edge = 1)",
         (unsigned long long)n);
    // 2 FF in the wrapper + 1 register of sys_rst in the core + 256 counter cycles
    CHECK(n >= 256 && n <= 260, "phy_rst_n release after %llu cycles, expected 256..260", (unsigned long long)n);
    bool high = true;
    for (int i = 0; i < 200; i++) { posedge(); high &= top->phy_rst_n; }
    CHECK(high, "phy_rst_n not stable high after the reset");
}

static void test_csr() {
    INFO("== CSR access");
    expect_rd(R_READY, 1, "reader_ready after reset");
    expect_rd(R_LEVEL, 0, "reader_level after reset");
    expect_rd(W_EV_STATUS, 0, "writer_ev_status after reset");
    expect_rd(W_EV_PENDING, 0, "writer_ev_pending after reset");
    expect_rd(R_EV_PENDING, 0, "reader_ev_pending after reset");
    expect_rd(W_ERRORS, 0, "writer_errors after reset");
    expect_rd(CRC_ERRORS, 0, "crc_errors after reset");
    expect_rd(PREAMBLE_ERRORS, 0, "preamble_errors after reset");
    expect_rd(W_EV_ENABLE, 0, "writer_ev_enable after reset");
    expect_rd(R_EV_ENABLE, 0, "reader_ev_enable after reset");
    expect_rd(PHY_CRG_RESET, 0, "crg_reset after reset");
    for (uint32_t a : {W_EV_ENABLE, R_EV_ENABLE}) {
        wr(a, 1); expect_rd(a, 1, "ev_enable = 1");
        wr(a, 0); expect_rd(a, 0, "ev_enable = 0");
    }
    CHECK(!top->irq, "irq with ev_enable 0");
    wr(R_SLOT, 1); expect_rd(R_SLOT, 1, "reader_slot = 1");
    wr(R_SLOT, 0); expect_rd(R_SLOT, 0, "reader_slot = 0");
    wr(R_LENGTH, 0x5EA); expect_rd(R_LENGTH, 0x5EA, "reader_length = 1514");
    wr(R_LENGTH, 0x03C); expect_rd(R_LENGTH, 0x03C, "reader_length = 60");
    wr(R_LENGTH, 0xFFFFFFFF);
    INFO("reader_length after writing 0xffffffff: 0x%x (width of the CSR)", rd(R_LENGTH));
    wr(R_LENGTH, 60);
    // read-only CSRs ignore writes
    wr(R_READY, 0); expect_rd(R_READY, 1, "reader_ready after a write of 0");
    // empty CSR space
    expect_rd(0x0000, 0, "0x0000");
    wr(0x0000, 0x12345678);
    expect_rd(0x0000, 0, "0x0000 after a write");
    expect_rd(0x1044, 0, "0x1044 (after the ethmac CSRs)");
    expect_rd(0x7FFC, 0, "0x7ffc");
    // TX slot memory: words and byte strobes
    for (int s = 0; s < NTX; s++) {
        uint32_t b = TX_BUF + s * SLOT_SIZE;
        wr(b, 0xA5A50000 | s); wr(b + 0x5F8, 0x5A5A0000 | s);
        expect_rd(b, 0xA5A50000 | s, "TX slot first word");
        expect_rd(b + 0x5F8, 0x5A5A0000 | s, "TX slot last word (0x5f8, word 382)");
    }
    wr(TX_BUF + 0x10, 0xFFFFFFFF);
    wr(TX_BUF + 0x10, 0x11223344, 0x5);
    expect_rd(TX_BUF + 0x10, 0xFF22FF44, "TX slot byte strobes 0101");
    wr(TX_BUF + 0x10, 0x55667788, 0x8);
    expect_rd(TX_BUF + 0x10, 0x5522FF44, "TX slot byte strobe 1000");
    wr(TX_BUF + 0x10, 0x00000000, 0x0);
    expect_rd(TX_BUF + 0x10, 0x5522FF44, "TX slot WSTRB 0");
    // RX slot is read only for the bus
    {
        uint32_t before = rd(RX_BUF + 0x20);
        uint32_t d; int r = axi_write(RX_BUF + 0x20, ~before, 0xF);
        uint32_t after = rd(RX_BUF + 0x20);
        INFO("write to an RX slot: BRESP=%d, word %s", r, after == before ? "unchanged" : "CHANGED");
        CHECK(r >= 0, "write to an RX slot hangs");
        CHECK(after == before, "RX slot changed by a bus write");
        (void)d;
    }
    // unmapped addresses: bus timeout response (OKAY + 0xffffffff), no hang
    uint64_t maxlat = 0;
    for (uint32_t a : {0xB000u, 0xC000u, 0xFFFCu}) {
        uint32_t d;
        int r = axi_read(a, d);
        // D3 accepted by the architect (E9.2): LiteX AXILite2Wishbone answers the
        // bus timeout with OKAY and 0xffffffff (no SLVERR); no hang is required
        CHECK(r == OKAY && d == 0xFFFFFFFF, "read 0x%04x RRESP=%d data 0x%08x, expected OKAY + 0xffffffff", a, r, d);
        CHECK(last_lat <= 1040, "read 0x%04x took %llu cycles", a, (unsigned long long)last_lat);
        maxlat = std::max(maxlat, last_lat);
        INFO("read 0x%04x: RRESP=%d data 0x%08x after %llu cycles", a, r, d, (unsigned long long)last_lat);
        r = axi_write(a, 0xCAFEF00D);
        CHECK(r == OKAY, "write 0x%04x BRESP=%d, expected OKAY", a, r);
        CHECK(last_lat <= 1040, "write 0x%04x took %llu cycles", a, (unsigned long long)last_lat);
        maxlat = std::max(maxlat, last_lat);
        INFO("write 0x%04x: BRESP=%d after %llu cycles", a, r, (unsigned long long)last_lat);
    }
    expect_rd(R_READY, 1, "reader_ready after timeout accesses");
    expect_rd(TX_BUF, 0xA5A50000, "TX slot after timeout accesses");
    // latency of a CSR read / write (no jitter only meaningful)
    uint32_t d; axi_read(R_READY, d); uint64_t lr = last_lat;
    axi_write(R_SLOT, 0); uint64_t lw = last_lat;
    INFO("latency: CSR read %llu, CSR write %llu cycles (incl. jitter)", (unsigned long long)lr, (unsigned long long)lw);
    // simultaneous AR and AW/W (an interconnect may issue both)
    {
        top->s_axi_awaddr = R_LENGTH; top->s_axi_wdata = 0x123; top->s_axi_wstrb = 0xF;
        top->s_axi_araddr = R_SLOT;
        top->s_axi_awvalid = 1; top->s_axi_wvalid = 1; top->s_axi_arvalid = 1;
        top->s_axi_bready = 1; top->s_axi_rready = 1;
        bool aw = false, w = false, ar = false, b = false, r = false;
        int bresp = -1, rresp = -1; uint32_t rdata = 0;
        uint64_t c = 0;
        while (!(b && r) && c < AXI_TIMEOUT) {
            top->s_axi_awvalid = !aw; top->s_axi_wvalid = !w; top->s_axi_arvalid = !ar;
            top->eval();
            bool haw = top->s_axi_awvalid && top->s_axi_awready, hw = top->s_axi_wvalid && top->s_axi_wready;
            bool har = top->s_axi_arvalid && top->s_axi_arready;
            bool hb = top->s_axi_bvalid && !b, hr = top->s_axi_rvalid && !r;
            if (hb) bresp = top->s_axi_bresp;
            if (hr) { rresp = top->s_axi_rresp; rdata = top->s_axi_rdata; }
            posedge(); c++;
            aw |= haw; w |= hw; ar |= har; b |= hb; r |= hr;
            top->s_axi_bready = !b; top->s_axi_rready = !r;
        }
        top->s_axi_awvalid = top->s_axi_wvalid = top->s_axi_arvalid = 0;
        top->s_axi_bready = top->s_axi_rready = 0; top->eval();
        CHECK(b && r, "simultaneous read and write: hang (b=%d r=%d)", b, r);
        CHECK(bresp == OKAY && rresp == OKAY && rdata == 0, "simultaneous read/write: bresp %d rresp %d rdata 0x%x",
              bresp, rresp, rdata);
        expect_rd(R_LENGTH, 0x123, "reader_length after simultaneous write");
        wr(R_LENGTH, 60);
        INFO("simultaneous AR + AW/W: done in %llu cycles", (unsigned long long)c);
    }
    INFO("max bus timeout latency %llu cycles", (unsigned long long)maxlat);
}

static void test_mdio() {
    INFO("== MDIO");
    wr(PHY_MDIO_W, 0x7); cycles(2);
    CHECK(top->mdc == 1 && top->mdio_o == 1 && top->mdio_t == 0, "mdio_w=7: mdc %d mdio_o %d mdio_t %d",
          top->mdc, top->mdio_o, top->mdio_t);
    expect_rd(PHY_MDIO_W, 7, "mdio_w readback");
    wr(PHY_MDIO_W, 0x3); cycles(2);
    CHECK(top->mdc == 1 && top->mdio_o == 0 && top->mdio_t == 0, "mdio_w=3: mdc %d mdio_o %d mdio_t %d",
          top->mdc, top->mdio_o, top->mdio_t);
    wr(PHY_MDIO_W, 0x4); cycles(2);
    CHECK(top->mdc == 0 && top->mdio_t == 1, "mdio_w=4: mdc %d mdio_t %d", top->mdc, top->mdio_t);
    wr(PHY_MDIO_W, 0x0); cycles(2);
    CHECK(top->mdc == 0 && top->mdio_t == 1, "mdio_w=0: mdc %d mdio_t %d", top->mdc, top->mdio_t);
    for (int v : {1, 0, 1, 0}) {
        top->mdio_i = v; top->eval();
        cycles(3);
        expect_rd(PHY_MDIO_R, v, "mdio_r");
    }
    // synchroniser latency: value visible in the CSR after N cycles
    top->mdio_i = 1; top->eval();
    int n = 0;
    while (n < 10) { uint32_t d; axi_read(PHY_MDIO_R, d); if (d & 1) break; n++; }
    top->mdio_i = 0; top->eval();
    INFO("mdio_i -> mdio_r visible on read #%d after the change", n);
    // the bit-bang clock toggles as fast as the CSR writes
    for (int i = 0; i < 8; i++) {
        wr(PHY_MDIO_W, (i & 1) | 0x2);
        CHECK(top->mdc == (i & 1), "mdc does not follow mdio_w bit0");
    }
    wr(PHY_MDIO_W, 0);
}

static void test_crg_reset() {
    INFO("== crg_reset");
    CHECK(top->phy_rst_n, "phy_rst_n low before crg_reset");
    wr(PHY_CRG_RESET, 1);
    int n = 0;
    while (top->phy_rst_n && n < 10) { posedge(); n++; }
    CHECK(!top->phy_rst_n, "phy_rst_n not low with crg_reset = 1");
    expect_rd(PHY_CRG_RESET, 1, "crg_reset readback");
    bool low = true;
    for (int i = 0; i < 300; i++) { posedge(); low &= !top->phy_rst_n; }
    CHECK(low, "phy_rst_n not held low with crg_reset = 1");
    wr(PHY_CRG_RESET, 0);
    n = 0;
    while (!top->phy_rst_n && n < 10) { posedge(); n++; }
    CHECK(top->phy_rst_n, "phy_rst_n not high after crg_reset = 0");
    INFO("phy_rst_n high %d cycles after the crg_reset = 0 B handshake", n);
    // nothing may be sent or received after the PHY reset without a request
    size_t nf = txm.nframes;
    cycles(3000);
    uint32_t st = rd(W_EV_STATUS);
    INFO("after crg_reset: %llu spurious TX frames (last %zu B on the wire), writer ev_status %u",
         (unsigned long long)(txm.nframes - nf), txm.nframes > nf ? txm.frames.back().size() : (size_t)0, st);
    defect("crgfifo", txm.nframes == nf, "crg_reset: %llu TX frames sent without a request",
           (unsigned long long)(txm.nframes - nf));
    defect("crgfifo", st == 0, "crg_reset: RX frame (length %u) reported without MII RX activity", st ? rd(W_LENGTH) : 0);
    if (st) drain_rx("after crg_reset");
}

// TX of N bytes from a TX slot, checked on the wire and (loopback) in RX
static void tx_rx_one(size_t n, int slot, bool loop) {
    char what[64];
    snprintf(what, sizeof what, "loopback N=%zu slot %d", n, slot);
    std::vector<uint8_t> p = rand_payload(n, (uint8_t)n);
    write_tx_slot(slot, p);
    size_t nf = txm.frames.size();
    wr(R_SLOT, slot);
    wr(R_LENGTH, n);
    expect_rd(R_READY, 1, "reader_ready before start");
    wr(R_START, 1);
    if (!wait_for([&] { return txm.frames.size() > nf; }, 200000)) { fail("%s: no TX frame", what); return; }
    check_tx_wire(txm.frames.back(), p);
    CHECK(poll(R_EV_PENDING, 1, 1, 2000), "%s: reader ev_pending not set after TX", what);
    if (loop) {
        std::vector<uint8_t> exp = p;
        exp.resize(std::max<size_t>(n, 60), 0);
        rx_expect(exp, what);
    }
    // TX done is sticky until W1C
    cycles(50);
    expect_rd(R_EV_PENDING, 1, "reader ev_pending sticky");
    wr(R_EV_PENDING, 1);
    expect_rd(R_EV_PENDING, 0, "reader ev_pending after W1C");
}

static void test_loopback() {
    INFO("== TX -> RX loopback");
    txm.loopback = true;
    uint32_t crc0 = rd(CRC_ERRORS), pre0 = rd(PREAMBLE_ERRORS), err0 = rd(W_ERRORS);
    int slot = 0;
    for (size_t n : {60, 61, 512, 1514, 14, 42, 59, 62, 63, 64, 65, 1513, 1000}) {
        tx_rx_one(n, slot, true);
        slot ^= 1;
    }
    // two queued TX frames (both TX slots) back to back
    std::vector<uint8_t> a = rand_payload(100, 0xA1), b = rand_payload(301, 0xB2);
    write_tx_slot(0, a); write_tx_slot(1, b);
    size_t nf = txm.frames.size();
    wr(R_SLOT, 0); wr(R_LENGTH, a.size()); wr(R_START, 1);
    wr(R_SLOT, 1); wr(R_LENGTH, b.size()); wr(R_START, 1);
    uint32_t lvl = rd(R_LEVEL), rdy = rd(R_READY);
    INFO("after 2 starts: reader_level %u reader_ready %u", lvl, rdy);
    CHECK(wait_for([&] { return txm.frames.size() >= nf + 2; }, 400000), "2 queued TX frames not sent");
    if (txm.frames.size() >= nf + 2) {
        check_tx_wire(txm.frames[nf], a);
        check_tx_wire(txm.frames[nf + 1], b);
        uint64_t g = txm.gaps.back();
        CHECK(g >= 8, "inter frame gap %llu MII clocks", (unsigned long long)g);
        defect("ifg", g >= 24, "inter frame gap %llu MII clocks (< 24 = 96 bit times)", (unsigned long long)g);
        INFO("inter frame gap of back-to-back TX: %llu MII clocks", (unsigned long long)g);
    }
    std::vector<uint8_t> ea = a; ea.resize(100); rx_expect(ea, "queued A");
    rx_expect(b, "queued B");
    wr(R_EV_PENDING, 1);
    expect_rd(R_READY, 1, "reader_ready after the queue drained");
    expect_rd(R_LEVEL, 0, "reader_level after the queue drained");
    CHECK(rd(CRC_ERRORS) == crc0 && rd(W_ERRORS) == err0, "crc/writer error counters changed during good loopback frames");
    {
        uint32_t pre1 = rd(PREAMBLE_ERRORS);
        INFO("preamble_errors after %llu good RX frames: %u -> %u", (unsigned long long)rxd.frames_started, pre0, pre1);
        defect("preamble", pre1 == pre0, "preamble_errors %u -> %u during good loopback frames", pre0, pre1);
    }
    uint64_t gmin = *std::min_element(txm.gaps.begin(), txm.gaps.end());
    INFO("minimum TX inter frame gap seen: %llu MII clocks", (unsigned long long)gmin);

    INFO("== loopback with a corrupted byte");
    for (size_t pos : {20, 59, 400}) {
        uint32_t c0 = rd(CRC_ERRORS), e0 = rd(W_ERRORS), p0 = rd(PREAMBLE_ERRORS);
        std::vector<uint8_t> p = rand_payload(512, 0xEE);
        write_tx_slot(0, p);
        txm.corrupt_nib = 16 + 2 * pos + 1; // high nibble of payload byte pos
        size_t nf = txm.frames.size();
        wr(R_SLOT, 0); wr(R_LENGTH, p.size()); wr(R_START, 1);
        CHECK(wait_for([&] { return txm.frames.size() > nf; }, 200000), "corrupted test: no TX frame");
        wait_rx_idle();
        uint32_t c1 = rd(CRC_ERRORS), e1 = rd(W_ERRORS), p1 = rd(PREAMBLE_ERRORS), st = rd(W_EV_STATUS);
        INFO("corrupted byte %zu: crc_errors %u->%u, writer_errors %u->%u, preamble_errors %u->%u, ev_status %u",
             pos, c0, c1, e0, e1, p0, p1, st);
        defect("crc", c1 == c0 + 1, "corrupted byte %zu: crc_errors %u -> %u", pos, c0, c1);
        defect("crc", st == 0, "corrupted frame (byte %zu) delivered to an RX slot (length %u)", pos, st ? rd(W_LENGTH) : 0);
        defect("preamble", p1 == p0, "corrupted byte: preamble_errors %u -> %u", p0, p1);
        if (st) drain_rx("corrupted frame");
        wr(R_EV_PENDING, 1);
    }
    // the next good frame is received normally
    tx_rx_one(128, 1, true);
    txm.loopback = false;
}

static void test_rx_direct() {
    INFO("== RX direct (frames built by the testbench)");
    uint32_t err0 = rd(W_ERRORS), crc0 = rd(CRC_ERRORS), pre0 = rd(PREAMBLE_ERRORS);
    for (size_t n : {60, 61, 64, 127, 1514, 1500, 1530}) {
        std::vector<uint8_t> p = rand_payload(n, 0x40 + (uint8_t)(n & 0x3F));
        rx_push_frame(wire_frame(p));
        char what[48]; snprintf(what, sizeof what, "RX direct N=%zu", n);
        rx_expect(p, what);
    }
    CHECK(rd(W_ERRORS) == err0 && rd(CRC_ERRORS) == crc0, "crc/writer error counters changed for good RX frames");
    defect("preamble", rd(PREAMBLE_ERRORS) == pre0, "preamble_errors changed for good RX frames");
    // runt frame (no minimum length check in the MAC: informative)
    {
        std::vector<uint8_t> p = rand_payload(20, 0x77);
        rx_push_frame(wire_frame(p));
        wait_rx_idle();
        uint32_t st = rd(W_EV_STATUS);
        INFO("RX runt 20 B: ev_status %u length %u", st, st ? rd(W_LENGTH) : 0);
        if (st) wr(W_EV_PENDING, 1);
    }
    // oversize frame (> eth_mtu 1530): dropped
    {
        uint32_t e0 = rd(W_ERRORS);
        std::vector<uint8_t> p = rand_payload(1600, 0x78);
        rx_push_frame(wire_frame(p));
        wait_rx_idle();
        uint32_t st = rd(W_EV_STATUS), e1 = rd(W_ERRORS);
        INFO("RX oversize 1600 B: ev_status %u writer_errors %u->%u", st, e0, e1);
        CHECK(st == 0, "oversize frame delivered");
        if (st) wr(W_EV_PENDING, 1);
    }
    // bad FCS
    {
        uint32_t c0 = rd(CRC_ERRORS);
        std::vector<uint8_t> w = wire_frame(rand_payload(200, 0x79));
        w.back() ^= 0x01;
        rx_push_frame(w);
        wait_rx_idle();
        uint32_t c1 = rd(CRC_ERRORS), st = rd(W_EV_STATUS);
        INFO("RX bad FCS: crc_errors %u->%u ev_status %u", c0, c1, st);
        defect("crc", c1 == c0 + 1, "bad FCS not counted in crc_errors (%u -> %u)", c0, c1);
        defect("crc", st == 0, "frame with a bad FCS delivered");
        if (st) drain_rx("bad FCS");
    }
    // bad SFD
    {
        // (a) no 0xd5 anywhere after the bad SFD: the whole frame is a preamble error
        std::vector<uint8_t> w;
        do {
            std::vector<uint8_t> pl = rand_payload(200, 0x7A);
            for (auto &b : pl) if (b == 0xD5) b = 0xD6;
            w = wire_frame(pl, 0xD4);
        } while (std::count(w.begin() + 8, w.end(), 0xD5) != 0);
        uint32_t p0 = rd(PREAMBLE_ERRORS), c0 = rd(CRC_ERRORS);
        rx_push_frame(w);
        wait_rx_idle();
        uint32_t p1 = rd(PREAMBLE_ERRORS), c1 = rd(CRC_ERRORS), st = rd(W_EV_STATUS);
        INFO("RX bad SFD 0xD4: preamble_errors %u->%u crc_errors %u->%u ev_status %u", p0, p1, c0, c1, st);
        CHECK(st == 0, "frame with a bad SFD delivered (length %u)", st ? rd(W_LENGTH) : 0);
        CHECK(p1 >= p0 + 1, "bad SFD not counted in preamble_errors");
        defect("preamble", p1 == p0 + 1, "bad SFD: preamble_errors +%u (expected +1)", p1 - p0);
        if (st) drain_rx("bad SFD");
        // (b) bad SFD and a 0xd5 inside the payload: the preamble checker
        // starts the frame there, the remainder must be rejected by the FCS
        std::vector<uint8_t> pl = rand_payload(200, 0x7C);
        pl[50] = 0xD5;
        p0 = rd(PREAMBLE_ERRORS); c0 = rd(CRC_ERRORS);
        rx_push_frame(wire_frame(pl, 0xD4));
        wait_rx_idle();
        p1 = rd(PREAMBLE_ERRORS); c1 = rd(CRC_ERRORS); st = rd(W_EV_STATUS);
        INFO("RX bad SFD + 0xd5 at byte 50: preamble_errors %u->%u crc_errors %u->%u ev_status %u length %u",
             p0, p1, c0, c1, st, st ? rd(W_LENGTH) : 0);
        defect("crc", st == 0, "remainder of a frame with a bad SFD delivered (length %u)", st ? rd(W_LENGTH) : 0);
        defect("crc", c1 == c0 + 1, "remainder of a frame with a bad SFD: crc_errors %u -> %u", c0, c1);
        if (st) drain_rx("bad SFD remainder");
    }
    // a good frame after the errors
    std::vector<uint8_t> p = rand_payload(90, 0x7B);
    rx_push_frame(wire_frame(p));
    rx_expect(p, "RX after errors");
}

static void test_irq() {
    INFO("== level interrupt");
    CHECK(!top->irq, "irq high before the test");
    wr(W_EV_ENABLE, 1);
    std::vector<uint8_t> f1 = rand_payload(80, 0x91), f2 = rand_payload(90, 0x92);
    rx_push_frame(wire_frame(f1));
    rx_push_frame(wire_frame(f2));
    wait_rx_idle();
    CHECK(top->irq, "irq low with 2 RX frames pending");
    expect_rd(W_EV_STATUS, 1, "writer ev_status with 2 frames");
    int s1 = rd(W_SLOT);
    // release the first frame: irq must stay high (second frame pending)
    bool dropped = false;
    {
        // sample irq on every cycle of the W1C access and after it
        std::function<void()> dummy;
        int daw = 0; (void)daw;
        top->s_axi_awaddr = W_EV_PENDING; top->s_axi_wdata = 1; top->s_axi_wstrb = 0xF;
        top->s_axi_awvalid = 1; top->s_axi_wvalid = 1; top->s_axi_bready = 1;
        bool aw = false, w = false, b = false; uint64_t c = 0;
        while (!b && c < AXI_TIMEOUT) {
            top->s_axi_awvalid = !aw; top->s_axi_wvalid = !w; top->eval();
            bool haw = top->s_axi_awvalid && top->s_axi_awready, hw = top->s_axi_wvalid && top->s_axi_wready;
            bool hb = top->s_axi_bvalid;
            posedge(); c++;
            aw |= haw; w |= hw; b |= hb;
            dropped |= !top->irq;
        }
        top->s_axi_awvalid = top->s_axi_wvalid = 0; top->s_axi_bready = 0; top->eval();
        for (int i = 0; i < 50; i++) { posedge(); dropped |= !top->irq; }
    }
    CHECK(!dropped, "irq dropped after clearing the first of 2 frames (edge would be lost)");
    int s2 = rd(W_SLOT);
    CHECK(s2 == ((s1 + 1) & 3), "writer_slot %d after %d", s2, s1);
    expect_rd(W_LENGTH, 90, "second frame length");
    wr(W_EV_PENDING, 1);
    cycles(3);
    CHECK(!top->irq, "irq high after both frames cleared");
    expect_rd(W_EV_STATUS, 0, "writer ev_status after both cleared");
    // ev_enable = 0: pending but no irq
    wr(W_EV_ENABLE, 0);
    rx_push_frame(wire_frame(rand_payload(70, 0x93)));
    wait_rx_idle();
    expect_rd(W_EV_STATUS, 1, "ev_status with the irq disabled");
    expect_rd(W_EV_PENDING, 1, "ev_pending with the irq disabled");
    CHECK(!top->irq, "irq high with ev_enable 0");
    wr(W_EV_ENABLE, 1); cycles(2);
    CHECK(top->irq, "irq low after enabling with a frame pending");
    wr(W_EV_PENDING, 1); cycles(2);
    CHECK(!top->irq, "irq high after clearing");
    wr(W_EV_ENABLE, 0);
    // TX done: pulse event, sticky pending
    wr(R_EV_ENABLE, 1);
    CHECK(!top->irq, "irq high before TX");
    write_tx_slot(1, rand_payload(64, 0x94));
    size_t nf = txm.frames.size();
    wr(R_SLOT, 1); wr(R_LENGTH, 64); wr(R_START, 1);
    wait_for([&] { return txm.frames.size() > nf; }, 100000);
    CHECK(wait_for([] { return top->irq; }, 1000), "no irq after TX done");
    cycles(500);
    CHECK(top->irq, "TX done irq not sticky");
    expect_rd(R_EV_STATUS, 0, "reader ev_status (pulse source) after TX");
    wr(R_EV_PENDING, 1); cycles(2);
    CHECK(!top->irq, "irq high after the TX done W1C");
    wr(R_EV_ENABLE, 0);
    expect_rd(R_EV_PENDING, 0, "reader ev_pending");
}

static void test_overflow() {
    INFO("== RX overflow (4 slots)");
    uint32_t e0 = rd(W_ERRORS);
    std::vector<std::vector<uint8_t>> f;
    for (int i = 0; i < 5; i++) {
        f.push_back(rand_payload(100 + 10 * i, 0xC0 + i));
        rx_push_frame(wire_frame(f.back()));
    }
    wait_rx_idle();
    uint32_t e1 = rd(W_ERRORS);
    CHECK(e1 == e0 + 1, "writer_errors %u -> %u after 5 frames (expected +1)", e0, e1);
    INFO("5 frames without service: writer_errors %u -> %u", e0, e1);
    for (int i = 0; i < 4; i++) {
        char what[32]; snprintf(what, sizeof what, "overflow frame %d", i);
        rx_expect(f[i], what);
    }
    expect_rd(W_EV_STATUS, 0, "ev_status after 4 frames (5th dropped)");
    // service, then new frames are received normally
    for (int i = 0; i < 6; i++) {
        std::vector<uint8_t> p = rand_payload(200 + i, 0xD0 + i);
        rx_push_frame(wire_frame(p));
        rx_expect(p, "after overflow");
    }
    // overflow while frames are pending in all slots and then partly released
    for (int i = 0; i < 4; i++) rx_push_frame(wire_frame(rand_payload(64, 0xE0 + i)));
    wait_rx_idle();
    wr(W_EV_PENDING, 1); // one slot free
    std::vector<uint8_t> p = rand_payload(333, 0xEF);
    rx_push_frame(wire_frame(p));
    wait_rx_idle();
    for (int i = 0; i < 3; i++) { CHECK(rd(W_EV_STATUS) == 1, "pending frame missing"); wr(W_EV_PENDING, 1); }
    rx_expect(p, "frame into a released slot");
    CHECK(rd(W_ERRORS) == e1, "writer_errors changed after the overflow");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    uint32_t seed = 1;
    long ppm = 0;
    const char *arg;
    if ((arg = Verilated::commandArgsPlusMatch("seed=")) && *arg) seed = strtoul(arg + 6, nullptr, 0);
    if ((arg = Verilated::commandArgsPlusMatch("jitter=")) && *arg) jitter = atoi(arg + 8);
    if ((arg = Verilated::commandArgsPlusMatch("rx_ppm=")) && *arg) ppm = strtol(arg + 8, nullptr, 0);
    if ((arg = Verilated::commandArgsPlusMatch("verbose")) && *arg) verbose = true;
    if ((arg = Verilated::commandArgsPlusMatch("waive=")) && *arg) waive = arg + 7;
    rng.seed(seed);
    Verilated::randReset(2);
    Verilated::randSeed(seed);
    rx_half = (uint64_t)(20000 + ppm * 20000 / 1000000);
    top = new Vliteeth_axi;
    if ((arg = Verilated::commandArgsPlusMatch("trace=")) && *arg) {
        Verilated::traceEverOn(true);
        tfp = new VerilatedFstC;
        top->trace(tfp, 99);
        tfp->open(arg + 7);
    }
    INFO("waive '%s'", waive.c_str());
    INFO("seed %u jitter %d rx_clk half period %llu ps (tx 20000, aclk 6154)", seed, jitter,
         (unsigned long long)rx_half);
    top->aclk = 0; top->mii_tx_clk = 0; top->mii_rx_clk = 0;
    top->aresetn = 0;
    top->s_axi_awvalid = top->s_axi_wvalid = top->s_axi_arvalid = 0;
    top->s_axi_bready = top->s_axi_rready = 0;
    top->mii_rxd = 0; top->mii_rx_dv = 0; top->mii_rx_er = 0; top->mii_col = 0; top->mii_crs = 0;
    top->mdio_i = 0;
    top->eval();

    test_reset();
    test_csr();
    test_mdio();
    test_crg_reset();
    test_loopback();
    test_rx_direct();
    test_irq();
    test_overflow();
    // after a crg_reset in the middle of the run the MAC still works
    // crg_reset after traffic, with different FIFO pointer positions:
    // RX frame of 61 + 9 * k bytes and a TX frame before each reset
    INFO("== crg_reset after traffic + loopback");
    int corrupted = 0;
    for (int k = 0; k < 3; k++) {
        std::vector<uint8_t> p = rand_payload(61 + 9 * k, 0x60 + k);
        rx_push_frame(wire_frame(p));
        rx_expect(p, "RX before crg_reset");
        txm.loopback = false;
        write_tx_slot(0, rand_payload(97 + 13 * k, 0x70 + k));
        size_t nf = txm.frames.size();
        wr(R_SLOT, 0); wr(R_LENGTH, 97 + 13 * k); wr(R_START, 1);
        wait_for([&] { return txm.frames.size() > nf; }, 100000);
        wr(R_EV_PENDING, 1);
        cycles(500);
        test_crg_reset();
        txm.loopback = true;
        for (int i = 0; i < 2; i++) {
            int e0 = errors + known;
            fail_as = "crgfifo";
            tx_rx_one(300 + 100 * i, i & 1, true);
            fail_as = nullptr;
            int d = errors + known - e0;
            INFO("round %d loopback #%d after crg_reset: %s", k, i, d ? "CORRUPTED" : "ok");
            if (d) { corrupted++; drain_rx("after crg_reset"); }
        }
        txm.loopback = false;
    }
    INFO("crg_reset after traffic: %d corrupted loopback frames of 6", corrupted);

    CHECK(rxd.q.empty(), "RX queue not empty at the end");
    if (tfp) tfp->close();
    printf("INFO %d checks, %d errors, %d known (waived), %llu aclk cycles, %.1f us simulated, %llu TX frames, %llu RX frames\n",
           checks, errors, known, (unsigned long long)acycle, now_ps / 1e6, (unsigned long long)txm.nframes,
           (unsigned long long)rxd.frames_started);
    printf("RESULT: %s\n", errors ? "FAIL" : "PASS");
    top->final();
    delete top;
    return errors ? 1 : 0;
}
