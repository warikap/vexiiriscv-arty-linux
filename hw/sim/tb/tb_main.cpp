// Verilator testbench for the VexiiRiscv SoC netlist (VexiiArty, SocGen).
//
// Drives the netlist top directly (no Vivado wrapper yet) with C++ slave
// models on its two buses:
//   pBus (AXI4-Lite, uncached):
//     0x0000_0000  boot ROM, 64 KiB (read-only), loaded from +rom=<file.bin>
//     0x9000_0000  testbench control (simulation only):
//                    +0x0  write: end of test, value = exit code (0 = PASS)
//                    +0x4  write: character to stdout
//                    +0x8  write: log a word (stamped with the cycle number)
//     everything else: SLVERR on pBus
//   mBus (AXI4, ID 8 bit, 32 bit data, INCR/WRAP/FIXED bursts):
//     0x8000_0000  DDR, 256 MiB, sparse 4 KiB pages filled with 0xCC
//     everything else: DECERR
//
// Plusargs:
//   +rom=<file>           ROM image (.bin)
//   +max_cycles=<n>       timeout -> FAIL (default 2,000,000)
//   +mem_lat=<n>          mBus read/write response latency in cycles (default 8)
//   +io_lat=<n>           pBus response latency in cycles (default 2)
//   +expect_log=<v>       repeatable: the logged words must equal this sequence
//   +check_first_fetch=<a> FAIL unless the first bus read after reset is a
//                          pBus read of address <a> (and no mBus access precedes it)
//   +check_mtime_rate     logs 0 and 1 are mtime samples: their difference must
//                          match the cycle difference of the two log writes
//                          (1 tick per cycle, tolerance 1 %)
//   +info                 informative run: print the result, always exit 0
//   +trace=<file.fst>     FST waveform
//   +bus_log=<n>          print the first n bus transactions (default 0)
//
// Exit code: 0 = PASS, 1 = FAIL. Testbench messages go to stderr as "[TB] ...".

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

#include "VVexiiArty.h"
#include "verilated.h"
#include "verilated_fst_c.h"

static uint64_t g_cycle = 0;

#define TBLOG(...) do { fprintf(stderr, "[TB] %9llu: ", (unsigned long long)g_cycle); \
                        fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } while (0)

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

// ---------------------------------------------------------------------------
// Memories
// ---------------------------------------------------------------------------
static const uint32_t ROM_BASE = 0x00000000, ROM_SIZE = 64 * 1024;
static const uint32_t DDR_BASE = 0x80000000, DDR_SIZE = 256u * 1024 * 1024;
static const uint32_t SIMCTL_BASE = 0x90000000;

static std::vector<uint8_t> g_rom(ROM_SIZE, 0);

struct SparseRam {
    std::unordered_map<uint32_t, std::unique_ptr<uint8_t[]>> pages;
    uint8_t *page(uint32_t off) {
        auto &p = pages[off >> 12];
        if (!p) { p.reset(new uint8_t[4096]); memset(p.get(), 0xCC, 4096); }
        return p.get();
    }
    uint32_t rd32(uint32_t off) { uint32_t v; memcpy(&v, page(off) + (off & 4095), 4); return v; }
    void wr8(uint32_t off, uint8_t v) { page(off)[off & 4095] = v; }
};
static SparseRam g_ddr;

// ---------------------------------------------------------------------------
// Test state
// ---------------------------------------------------------------------------
struct LogEntry { uint64_t cycle; uint32_t value; };
static std::vector<LogEntry> g_logs;
static bool g_done = false;
static uint32_t g_exit_code = 0;
static uint64_t g_bus_log = 0;          // remaining transactions to print
static bool g_first_read_seen = false;
static bool g_first_read_ok = false;
static uint32_t g_first_read_addr = 0;
static const char *g_first_read_bus = "";

static void note_read(const char *bus, uint32_t addr)
{
    if (g_first_read_seen) return;
    g_first_read_seen = true;
    g_first_read_addr = addr;
    g_first_read_bus = bus;
    TBLOG("first read after reset: %s 0x%08x", bus, addr);
}

static void bus_log(const char *fmt, uint32_t a, uint32_t b, uint32_t c)
{
    if (!g_bus_log) return;
    g_bus_log--;
    fprintf(stderr, "[TB] %9llu: ", (unsigned long long)g_cycle);
    fprintf(stderr, fmt, a, b, c);
    fputc('\n', stderr);
}

// ---------------------------------------------------------------------------
// pBus: AXI4-Lite slave (ROM + simulation control)
// ---------------------------------------------------------------------------
struct LiteRsp { uint64_t ready_at; uint32_t data; uint8_t resp; };

struct PBus {
    std::deque<LiteRsp> r, b;
    std::deque<uint32_t> aw;                       // accepted write addresses
    std::deque<std::pair<uint32_t, uint8_t>> w;    // accepted write data/strb
    uint64_t lat = 2;

    uint32_t read(uint32_t addr, uint8_t &resp) {
        resp = 0;
        if (addr - ROM_BASE < ROM_SIZE) {
            uint32_t a = addr & ~3u, v;
            memcpy(&v, &g_rom[a - ROM_BASE], 4);
            return v;
        }
        if ((addr & 0xF0000000u) == SIMCTL_BASE) return 0;
        resp = 2;                                  // SLVERR
        TBLOG("pBus read of unmapped address 0x%08x", addr);
        return 0xDEADBEEF;
    }

    uint8_t write(uint32_t addr, uint32_t data, uint8_t strb) {
        (void)strb;
        if ((addr & 0xF0000000u) == SIMCTL_BASE) {
            switch (addr & 0xFF) {
            case 0x0:
                g_done = true; g_exit_code = data;
                TBLOG("simctl exit 0x%08x", data);
                break;
            case 0x4: putchar(data & 0xFF); fflush(stdout); break;
            case 0x8:
                g_logs.push_back({g_cycle, data});
                TBLOG("log[%zu] = 0x%08x (%u)", g_logs.size() - 1, data, data);
                break;
            default: break;
            }
            return 0;
        }
        TBLOG("pBus write to unmapped/read-only address 0x%08x data 0x%08x", addr, data);
        return 2;
    }

    // Called before the rising edge with the DUT outputs of this cycle.
    void sample(VVexiiArty *t) {
        if (t->pBus_arvalid && t->pBus_arready) {
            uint32_t a = t->pBus_araddr;
            note_read("pBus", a);
            uint8_t resp; uint32_t d = read(a, resp);
            bus_log("pBus AR 0x%08x -> 0x%08x resp %u", a, d, resp);
            r.push_back({g_cycle + lat, d, resp});
        }
        if (t->pBus_rvalid && t->pBus_rready) r.pop_front();
        if (t->pBus_awvalid && t->pBus_awready) aw.push_back(t->pBus_awaddr);
        if (t->pBus_wvalid && t->pBus_wready) w.push_back({t->pBus_wdata, t->pBus_wstrb});
        if (t->pBus_bvalid && t->pBus_bready) b.pop_front();
        while (!aw.empty() && !w.empty()) {
            bus_log("pBus AW 0x%08x W 0x%08x strb %x", aw.front(), w.front().first, w.front().second);
            uint8_t resp = write(aw.front(), w.front().first, w.front().second);
            b.push_back({g_cycle + lat, 0, resp});
            aw.pop_front(); w.pop_front();
        }
    }

    // Called after the rising edge: drive the inputs for the next cycle.
    void drive(VVexiiArty *t) {
        t->pBus_arready = r.size() < 4;
        t->pBus_awready = aw.size() < 4;
        t->pBus_wready = w.size() < 4;
        bool rv = !r.empty() && r.front().ready_at <= g_cycle;
        t->pBus_rvalid = rv;
        t->pBus_rdata = rv ? r.front().data : 0;
        t->pBus_rresp = rv ? r.front().resp : 0;
        bool bv = !b.empty() && b.front().ready_at <= g_cycle;
        t->pBus_bvalid = bv;
        t->pBus_bresp = bv ? b.front().resp : 0;
    }
};

// ---------------------------------------------------------------------------
// mBus: AXI4 slave (DDR)
// ---------------------------------------------------------------------------
struct Burst { uint64_t ready_at; uint32_t addr; uint8_t id, len, size, burst; };

static uint32_t burst_addr(const Burst &bu, unsigned beat)
{
    uint32_t bytes = 1u << bu.size;
    if (bu.burst == 0) return bu.addr;                     // FIXED
    uint32_t a = (bu.addr & ~(bytes - 1)) + beat * bytes;
    if (bu.burst == 2) {                                   // WRAP
        uint32_t total = bytes * (bu.len + 1u);
        uint32_t base = bu.addr & ~(total - 1);
        a = base + ((bu.addr + beat * bytes - base) % total);
    }
    return a;
}

static bool in_ddr(uint32_t a) { return a - DDR_BASE < DDR_SIZE; }

struct MBus {
    std::deque<Burst> ar, aw;
    std::deque<std::pair<uint32_t, uint8_t>> w;
    struct BRsp { uint64_t ready_at; uint8_t id, resp; };
    std::deque<BRsp> b;
    unsigned rbeat = 0, wbeat = 0;
    uint64_t lat = 8;
    uint64_t reads = 0, writes = 0;

    void sample(VVexiiArty *t) {
        if (t->mBus_arvalid && t->mBus_arready) {
            Burst bu{g_cycle + lat, t->mBus_araddr, t->mBus_arid, t->mBus_arlen,
                     t->mBus_arsize, t->mBus_arburst};
            note_read("mBus", bu.addr);
            bus_log("mBus AR 0x%08x id %u len %u", bu.addr, bu.id, bu.len);
            ar.push_back(bu); reads++;
        }
        if (t->mBus_rvalid && t->mBus_rready) {
            if (++rbeat > ar.front().len) { ar.pop_front(); rbeat = 0; }
        }
        if (t->mBus_awvalid && t->mBus_awready) {
            Burst bu{0, t->mBus_awaddr, t->mBus_awid, t->mBus_awlen,
                     t->mBus_awsize, t->mBus_awburst};
            bus_log("mBus AW 0x%08x id %u len %u", bu.addr, bu.id, bu.len);
            aw.push_back(bu); writes++;
        }
        if (t->mBus_wvalid && t->mBus_wready) {
            w.push_back({t->mBus_wdata, t->mBus_wstrb});
            if (t->mBus_wlast) w.push_back({0, 0xFF});     // marker: end of burst
        }
        if (t->mBus_bvalid && t->mBus_bready) b.pop_front();
        // Apply complete write bursts (AW + all W beats up to WLAST)
        while (!aw.empty()) {
            const Burst &bu = aw.front();
            size_t n = 0;
            while (n < w.size() && w[n].second != 0xFF) n++;
            if (n == w.size()) break;                      // WLAST not yet seen
            if (n != bu.len + 1u)
                TBLOG("mBus ERROR: AW len %u but %zu W beats", bu.len, n);
            bool ok = true;
            for (size_t i = 0; i < n; i++) {
                uint32_t a = burst_addr(bu, i);
                if (!in_ddr(a)) { ok = false; continue; }
                for (int k = 0; k < 4; k++)
                    if (w[i].second & (1u << k))
                        g_ddr.wr8((a & ~3u) - DDR_BASE + k, (w[i].first >> (8 * k)) & 0xFF);
            }
            if (!ok) TBLOG("mBus write outside DDR: 0x%08x", bu.addr);
            b.push_back({g_cycle + lat, bu.id, (uint8_t)(ok ? 0 : 3)});
            for (size_t i = 0; i <= n; i++) w.pop_front();
            aw.pop_front();
        }
    }

    void drive(VVexiiArty *t) {
        t->mBus_arready = ar.size() < 8;
        t->mBus_awready = aw.size() < 8;
        t->mBus_wready = 1;
        bool rv = !ar.empty() && ar.front().ready_at <= g_cycle;
        t->mBus_rvalid = rv;
        if (rv) {
            const Burst &bu = ar.front();
            uint32_t a = burst_addr(bu, rbeat);
            bool ok = in_ddr(a);
            t->mBus_rdata = ok ? g_ddr.rd32((a & ~3u) - DDR_BASE) : 0xDEC0DE1C;
            t->mBus_rresp = ok ? 0 : 3;
            t->mBus_rid = bu.id;
            t->mBus_rlast = rbeat == bu.len;
        } else {
            t->mBus_rdata = 0; t->mBus_rresp = 0; t->mBus_rid = 0; t->mBus_rlast = 0;
        }
        bool bv = !b.empty() && b.front().ready_at <= g_cycle;
        t->mBus_bvalid = bv;
        t->mBus_bid = bv ? b.front().id : 0;
        t->mBus_bresp = bv ? b.front().resp : 0;
    }
};

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
int main(int argc, char **argv)
{
    g_argc = argc; g_argv = argv;
    Verilated::commandArgs(argc, argv);

    std::string rom;
    if (!parg_str("rom", rom)) { TBLOG("missing +rom=<file>"); return 1; }
    {
        std::ifstream f(rom, std::ios::binary);
        if (!f) { TBLOG("cannot open %s", rom.c_str()); return 1; }
        std::vector<uint8_t> d((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
        if (d.size() > ROM_SIZE) { TBLOG("ROM image too large (%zu)", d.size()); return 1; }
        memcpy(g_rom.data(), d.data(), d.size());
        TBLOG("ROM %s (%zu bytes)", rom.c_str(), d.size());
    }

    const uint64_t max_cycles = parg_u64("max_cycles", 2000000);
    const bool info = parg_flag("info");
    g_bus_log = parg_u64("bus_log", 0);

    auto top = std::make_unique<VVexiiArty>();
    PBus pbus; MBus mbus;
    pbus.lat = parg_u64("io_lat", 2);
    mbus.lat = parg_u64("mem_lat", 8);

    std::unique_ptr<VerilatedFstC> tfp;
    std::string trace;
    if (parg_str("trace", trace)) {
        Verilated::traceEverOn(true);
        tfp.reset(new VerilatedFstC);
        top->trace(tfp.get(), 99);
        tfp->open(trace.c_str());
    }
    uint64_t time_ps = 0;
    auto dump = [&]() { if (tfp) tfp->dump(time_ps); time_ps += 6154; };

    top->peripheral_externalInterrupts_port = 0;
    top->litex_reset = 1;
    top->litex_clk = 0;
    pbus.drive(top.get()); mbus.drive(top.get());
    top->eval();

    const uint64_t RESET_CYCLES = 16;
    uint64_t reset_release = 0;
    for (g_cycle = 0; g_cycle < max_cycles && !g_done; g_cycle++) {
        // Low phase: settle combinational outputs, then sample handshakes
        top->litex_clk = 0;
        top->eval();
        dump();
        if (!top->litex_reset) { pbus.sample(top.get()); mbus.sample(top.get()); }
        // Rising edge
        top->litex_clk = 1;
        top->eval();
        dump();
        if (g_cycle + 1 == RESET_CYCLES) { top->litex_reset = 0; reset_release = g_cycle + 1; }
        pbus.drive(top.get()); mbus.drive(top.get());
    }
    if (tfp) tfp->close();

    // ---- Verdict --------------------------------------------------------
    int fails = 0;
    auto fail = [&](const char *what) { TBLOG("FAIL: %s", what); fails++; };

    TBLOG("cycles %llu (reset released at %llu), mBus bursts: %llu reads, %llu writes",
          (unsigned long long)g_cycle, (unsigned long long)reset_release,
          (unsigned long long)mbus.reads, (unsigned long long)mbus.writes);

    if (!g_done) fail("timeout (no simctl exit)");
    else if (g_exit_code != 0) {
        char m[64]; snprintf(m, sizeof m, "exit code 0x%08x", g_exit_code); fail(m);
    }

    std::string ff;
    if (parg_str("check_first_fetch", ff)) {
        uint32_t a = strtoul(ff.c_str(), nullptr, 0);
        g_first_read_ok = g_first_read_seen && !strcmp(g_first_read_bus, "pBus") && g_first_read_addr == a;
        if (!g_first_read_ok) fail("first read after reset is not a pBus read of the reset vector");
        else TBLOG("first fetch: pBus 0x%08x OK", a);
    }

    auto exp = parg_all("expect_log");
    if (!exp.empty()) {
        bool ok = exp.size() == g_logs.size();
        for (size_t i = 0; ok && i < exp.size(); i++)
            ok = strtoul(exp[i].c_str(), nullptr, 0) == g_logs[i].value;
        std::string got;
        for (auto &l : g_logs) { char s[16]; snprintf(s, sizeof s, " 0x%x", l.value); got += s; }
        TBLOG("logged words:%s", got.c_str());
        if (!ok) fail("logged words differ from +expect_log");
    }

    if (parg_flag("check_mtime_rate")) {
        if (g_logs.size() < 2) fail("mtime check: fewer than 2 log entries");
        else {
            uint64_t dc = g_logs[1].cycle - g_logs[0].cycle;
            uint64_t dm = (uint32_t)(g_logs[1].value - g_logs[0].value);
            double ratio = dc ? (double)dm / (double)dc : 0.0;
            TBLOG("mtime: delta %llu ticks over %llu cycles, ratio %.5f; mtime[0] = %u at cycle %llu "
                  "(%llu cycles after reset release)",
                  (unsigned long long)dm, (unsigned long long)dc, ratio, g_logs[0].value,
                  (unsigned long long)g_logs[0].cycle,
                  (unsigned long long)(g_logs[0].cycle - reset_release));
            if (dc < 1000) fail("mtime check: window too short");
            if (ratio < 0.99 || ratio > 1.01) fail("mtime rate is not 1 tick per cycle");
        }
    }

    if (info) {
        TBLOG("INFO run: %s (informative, exit 0)", fails ? "differs from the positive case" : "same as the positive case");
        return 0;
    }
    TBLOG("%s", fails ? "RESULT: FAIL" : "RESULT: PASS");
    return fails ? 1 : 0;
}
