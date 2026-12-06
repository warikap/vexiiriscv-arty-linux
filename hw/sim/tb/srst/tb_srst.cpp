// E10.3: soft reset logic of the top level hw/ArtyVexii/src/rtl/arty_vexii.v
// (unmodified file, block design and primitives stubbed, tb_srst_top.v).
//
// Clocks: clk_25 (40 ns, free running like the clk_wiz output) and ui_clk
// (12.308 ns). Unless a scenario disables it, ui_clk follows the MIG: it stops
// while soc_rstn (BD port ck_rst = MIG sys_rst) is low, restarts UI_RESTART
// after the release, the GPIO register (gpio2_o) is cleared by the peripheral
// reset 16 ui_clk cycles later and init_calib_complete rises CALIB later.
//
// Checked on every evaluation:
//   sys_ck_rst   == ck_rst & ~srst_active      (BD port ck_rst)
//   uart_rxd_out == uart_txd | ~soc_rstn | ~init_calib_complete
//   led          == {gpio2_o[2:0], init_calib_complete}
// Checked per scenario: number of srst_active pulses, pulse length in clk_25
// cycles (32768), latency from the GPIO register to srst_active, counter
// back at 0 after a pulse, no pulse after power-up.
//
// Exit code 0 = PASS. Plusargs: +trace=<file.fst>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <string>

#include "Vtb_srst_top.h"
#include "verilated.h"
#include "verilated_fst_c.h"

static const uint64_t T25 = 40000;          // ps
static const uint64_t TUI = 12308;          // ps
static const uint64_t PULSE = 32768;        // expected clk_25 cycles
static const uint64_t UI_RESTART = 20000000;   // 20 us MIG PLL lock (model)
static const uint64_t CALIB = 60000000;        // 60 us calibration (model)

static std::unique_ptr<Vtb_srst_top> top;
static std::unique_ptr<VerilatedFstC> tfp;
static uint64_t now = 0, next25 = T25 / 2, nextui = TUI / 2;
static bool c25 = false, cui = false;
static bool ui_follow_mig = true;           // ui_clk stops in reset
static bool ui_run = true;
static uint64_t ui_restart_at = 0, ui_clear_at = 0, calib_at = 0;
static uint64_t ui_edges_since_restart = 0;
static unsigned fails = 0, checks_ok = 0;
static uint64_t n25 = 0;                    // clk_25 rising edges

// pulse monitor
static unsigned pulses = 0;
static uint64_t pulse_start = 0, last_len = 0;
static bool prev_active = false;
static uint64_t req_at25 = 0, last_latency = 0;   // clk_25 edge count when the request was set
static bool req_pending = false;
static bool cnt_nonzero_idle = false;

#define FAIL(...) do { fails++; if (fails < 50) { fprintf(stderr, "FAIL @%llu ns: ", (unsigned long long)(now / 1000)); \
                       fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } } while (0)

static void eval_and_check()
{
    top->eval();
    if (tfp) tfp->dump(now);
    const bool active = top->srst_active;
    const bool soc_rstn = top->ck_rst && !active;
    if (top->sys_ck_rst != soc_rstn) FAIL("sys_ck_rst=%d, expected ck_rst&~srst_active=%d", top->sys_ck_rst, soc_rstn);
    const bool tx = top->uart_txd_drv || !soc_rstn || !top->calib_drv;
    if (top->uart_rxd_out != tx) FAIL("uart_rxd_out=%d, expected %d", top->uart_rxd_out, tx);
    const unsigned led = ((top->gpio2_drv & 7u) << 1) | (top->calib_drv ? 1u : 0u);
    if (top->led != led) FAIL("led=0x%x, expected {gpio2[2:0],calib}=0x%x (gpio2=0x%x)", top->led, led, top->gpio2_drv);
}

static void on_edge25()
{
    n25++;
    const bool active = top->srst_active;
    if (active && !prev_active) {
        pulses++;
        pulse_start = n25;
        if (req_pending) { last_latency = n25 - req_at25; req_pending = false; }
        fprintf(stderr, "INFO @%llu ns: srst_active rises (pulse %u), %llu clk_25 edges after the request\n",
                (unsigned long long)(now / 1000), pulses, (unsigned long long)last_latency);
    }
    if (!active && prev_active) {
        last_len = n25 - pulse_start;
        fprintf(stderr, "INFO @%llu ns: srst_active falls, pulse %u = %llu clk_25 cycles (%.3f ms)\n",
                (unsigned long long)(now / 1000), pulses, (unsigned long long)last_len, last_len * 40e-6);
    }
    if (!active && top->srst_cnt != 0) cnt_nonzero_idle = true;
    prev_active = active;
}

// MIG model: ui_clk stop / restart, peripheral reset of the GPIO, calibration
static void mig_model()
{
    if (!ui_follow_mig) return;
    const bool soc_rstn = top->sys_ck_rst;
    if (!soc_rstn) {
        if (ui_run) { ui_run = false; top->calib_drv = 0; }
        ui_restart_at = 0;
    } else if (!ui_run && !ui_restart_at) {
        ui_restart_at = now + UI_RESTART;
    }
    if (!ui_run && ui_restart_at && now >= ui_restart_at) {
        ui_run = true; ui_restart_at = 0; ui_edges_since_restart = 0;
        ui_clear_at = 1; calib_at = now + CALIB;
    }
    if (calib_at && now >= calib_at) { top->calib_drv = 1; calib_at = 0; }
}

static void step()
{
    uint64_t t = std::min(next25, nextui);
    now = t;
    if (t == next25) {
        c25 = !c25; top->clk_25 = c25; next25 += T25 / 2;
        eval_and_check();
        if (c25) on_edge25();
    }
    if (t == nextui) {
        nextui += TUI / 2;
        if (ui_run) {
            cui = !cui; top->ui_clk = cui;
            eval_and_check();
            if (cui) {
                ui_edges_since_restart++;
                if (ui_clear_at && ui_edges_since_restart >= 16) {   // peripheral reset clears GPIO2
                    if (top->gpio2_drv) fprintf(stderr, "INFO @%llu ns: peripheral reset clears GPIO2 (0x%x -> 0)\n",
                                                (unsigned long long)(now / 1000), top->gpio2_drv);
                    top->gpio2_drv = 0; ui_clear_at = 0; eval_and_check();
                }
            }
        }
    }
    mig_model();
}

static void run_for(uint64_t ps) { uint64_t end = now + ps; while (now < end) step(); }

// set the GPIO2 register right after a ui_clk rising edge (as the AXI GPIO does)
static void gpio_set(unsigned v)
{
    if (ui_run) { while (!(cui && now == nextui - TUI / 2)) step(); }
    if ((v & 8) && !(top->gpio2_drv & 8)) { req_at25 = n25; req_pending = true; }
    top->gpio2_drv = v & 0xF;
    eval_and_check();
}

static void expect(bool c, const char *what)
{
    if (c) { checks_ok++; fprintf(stderr, "PASS: %s\n", what); }
    else FAIL("%s", what);
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    top.reset(new Vtb_srst_top);
    const char *tr = Verilated::commandArgsPlusMatch("trace=");
    if (tr && *tr) {
        Verilated::traceEverOn(true);
        tfp.reset(new VerilatedFstC);
        top->trace(tfp.get(), 99);
        tfp->open(tr + 7);
    }
    // power-up: GPIO 0 (C_DOUT_DEFAULT_2 = 0), button released, calibration pending
    top->ck_rst = 1; top->gpio2_drv = 0; top->calib_drv = 0; top->uart_txd_drv = 1;
    top->clk_25 = 0; top->ui_clk = 0;
    eval_and_check();
    expect(!top->srst_active && top->srst_cnt == 0 && top->srst_sync == 0 && !top->srst_prev,
           "power-up: srst_active/srst_cnt/srst_sync/srst_prev = 0 before the first clock edge (INIT 0)");
    expect(top->uart_rxd_out == 1, "power-up: UART TX idle (1) before calibration");

    // ---- A: power-up, no request ----
    run_for(CALIB); top->calib_drv = 1; eval_and_check();
    run_for(3000000000ull);    // 3 ms
    expect(pulses == 0, "A: no soft reset pulse after power-up (3 ms, GPIO2 = 0)");

    // ---- B: one request, MIG-like behaviour (ui_clk stops, GPIO frozen, cleared after restart) ----
    gpio_set(0x5);
    run_for(1000000);
    top->uart_txd_drv = 0; eval_and_check();          // UART sending a 0 bit at the moment of the reset
    gpio_set(0xD);                                    // read-modify-write: LEDs 101 kept, bit 3 set
    expect(top->led == 0xB, "B: led[3:1] = gpio2[2:0] = 101 with bit 3 set (led = 0xB, bit 3 not on any LED)");
    run_for(10 * T25);
    expect(pulses == 1 && top->srst_active, "B: srst_active pulse started");
    expect(last_latency >= 2 && last_latency <= 3, "B: request -> srst_active within 2..3 clk_25 edges (2-FF + edge)");
    expect(top->sys_ck_rst == 0, "B: soc_rstn (BD ck_rst) = 0 during the pulse");
    expect(top->uart_rxd_out == 1, "B: UART TX forced to 1 during the reset (uart_txd = 0)");
    expect(!ui_run, "B: ui_clk stopped (MIG model) during the reset");
    run_for(PULSE * T25);
    expect(pulses == 1 && last_len == PULSE, "B: exactly one pulse of 32768 clk_25 cycles (1.311 ms)");
    run_for(200000000);    // ui_clk restart, GPIO cleared by the peripheral reset
    expect(top->gpio2_drv == 0, "B: GPIO2 cleared after the restart (bit 3 falls)");
    top->uart_txd_drv = 1;
    run_for(3000000000ull);
    expect(pulses == 1, "B: no second pulse after the reset (bit 3 kept during the reset, cleared after it, 3 ms)");
    expect(!cnt_nonzero_idle, "B: srst_cnt back at 0 when idle");

    // ---- C: bit 3 drops and rises again during the pulse, stays 1 after it ----
    ui_follow_mig = false; ui_run = true; top->calib_drv = 1;
    unsigned p0 = pulses;
    gpio_set(0x8);
    run_for(5000 * T25);  gpio_set(0x0);
    run_for(5000 * T25);  gpio_set(0x8);
    run_for(5000 * T25);  gpio_set(0x0);
    run_for(5000 * T25);  gpio_set(0x8);
    run_for(5000 * T25);  gpio_set(0x0);
    run_for(5000 * T25);  gpio_set(0x8);              // high again until after the pulse
    run_for(PULSE * T25);
    expect(pulses == p0 + 1 && last_len == PULSE, "C: bit 3 toggled 6x during the pulse: one pulse of 32768 cycles");
    run_for(3000000000ull);
    expect(pulses == p0 + 1 && !top->srst_active, "C: bit 3 still 1 after the pulse: no new pulse (edge, not level), 3 ms");
    gpio_set(0x0);
    run_for(1000000000ull);
    expect(pulses == p0 + 1, "C: bit 3 falls after the pulse: no pulse");

    // ---- D: a new rising edge after the end of a pulse is a new request ----
    gpio_set(0x8);
    run_for((PULSE + 100) * T25);
    expect(pulses == p0 + 2 && last_len == PULSE, "D: new rising edge after the pulse -> second pulse of 32768 cycles");
    gpio_set(0x0);
    run_for(1000000000ull);

    // ---- E: RESET button (ck_rst) alone ----
    unsigned p1 = pulses;
    top->uart_txd_drv = 0;
    top->ck_rst = 0; eval_and_check();
    expect(top->sys_ck_rst == 0 && top->uart_rxd_out == 1, "E: ck_rst = 0 -> soc_rstn = 0, UART TX = 1");
    run_for(100000000);
    top->ck_rst = 1; eval_and_check();
    run_for(1000000000ull);
    expect(pulses == p1, "E: ck_rst does not start a soft reset pulse");
    top->uart_txd_drv = 1; eval_and_check();

    // ---- F: LED mapping, every GPIO2 value ----
    bool led_ok = true;
    for (unsigned v = 0; v < 8; v++) {   // bit 3 kept 0 here (a 1 would reset)
        gpio_set(v); run_for(TUI);
        if (top->led != (((v & 7u) << 1) | 1u)) led_ok = false;
    }
    expect(led_ok, "F: led[3:1] = gpio2[2:0] for all 8 values, led[0] = init_calib_complete");

    if (tfp) tfp->close();
    top->final();
    tfp.reset();
    fprintf(stderr, "summary: %u checks passed, %u failures, %u pulses, %llu clk_25 edges, %.3f ms simulated\n",
            checks_ok, fails, pulses, (unsigned long long)n25, now / 1e9);
    top.reset();
    if (fails) { fprintf(stderr, "RESULT: FAIL\n"); return 1; }
    fprintf(stderr, "RESULT: PASS\n");
    return 0;
}
