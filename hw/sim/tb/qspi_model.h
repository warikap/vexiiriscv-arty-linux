// Register-level model of the Xilinx AXI Quad SPI (PG153) in legacy
// AXI4-Lite mode, standard SPI (x1), master, FIFO depth 256, one slave
// select, connected to a 16 MB SPI NOR flash model.
//
// Transfer width (C_NUM_TRANSFER_BITS, member 'bits'): 8 or 32 (default 32,
// as in the block design since a5c2f81). FIFO entries, occupancy registers
// and DTR/DRR accesses are words of that width. Wire order MSB first: with
// 32 bits the first byte on the bus is DTR[31:24] and the first received
// byte lands in DRR[31:24]; a word takes 4 x byte_cycles.
//
// Copied from biriscv-arty-linux (https://github.com/warikap/biriscv-arty-linux). Used by tb_soc.cpp (AXI window 0x9300_0000, 64 KB) and by the
// stand-alone unit test qspi_unit.cpp. Header only; the includer may
// define QSPI_LOG(...) (printf-like, one line) before including.
//
// Registers (offsets in the AXI-Lite window, 32-bit accesses):
//   0x1C DGIER  global interrupt enable (bit 31)
//   0x20 IPISR  interrupt status, toggle on write
//   0x28 IPIER  interrupt enable
//   0x40 SRR    write 0x0000000A = soft reset (other values: warning)
//   0x60 SPICR  0 LOOP, 1 SPE, 2 MASTER, 3 CPOL, 4 CPHA, 5 TX FIFO reset,
//               6 RX FIFO reset, 7 manual SS, 8 master transaction inhibit,
//               9 LSB first; reset 0x180; bits 5/6 self-clearing
//   0x64 SPISR  0 RX_EMPTY, 1 RX_FULL, 2 TX_EMPTY, 3 TX_FULL, 4 MODF,
//               5 SLAVE_MODE_SELECT (1, SPISEL not driven); reset 0x25
//   0x68 DTR    write: push a byte into the TX FIFO (full: dropped + warning)
//   0x6C DRR    read: pop a byte from the RX FIFO (empty: SLVERR + warning,
//               or 0/OKAY with drr_empty_ok)
//   0x70 SPISSR bit 0 = SS0, active low; reset 0x1
//   0x74 TX FIFO occupancy (entries - 1), 0x78 RX FIFO occupancy (entries - 1)
//
// Transfer engine: one word at a time while SPE=1, MASTER=1, inhibit=0 and
// the TX FIFO is not empty. A byte takes byte_cycles CPU cycles (SCK ratio
// 2 -> 8 bits x 2 = 16); the first byte after an idle period additionally
// waits start_cycles. TX_EMPTY is set as soon as the last byte has moved
// from the FIFO into the shift register, i.e. up to byte_cycles BEFORE the
// matching RX byte is in DRR (software must poll RX_EMPTY for read data).
// Every shifted byte is written to the RX FIFO (RX full: byte lost, DRR
// overrun, warning).
//
// Slave select: manual mode (SPICR bit 7) -> SS0 = SPISSR bit 0 while SPE=1;
// automatic mode -> SS0 asserted (if SPISSR bit 0 = 0) only while bytes are
// shifted back to back; it is released as soon as the TX FIFO runs empty.
// The flash sees a command as all bytes between an SS0 falling and rising
// edge.
//
// STARTUPE2 (option startup_lost_clocks, e.g. 3): after configuration the
// first USRCCLKO cycles are not output on CCLK (UG470), so the flash misses
// the first bits; the model marks the command that contains them as garbled
// (flash answers 0xFF until SS0 rises). Only once after power-up, not after
// a soft reset.
//
// Flash commands: 0x9F RDID, 0x03 READ (24-bit address), 0x0B FAST_READ
// (24-bit address + 8 dummy clocks), 0x05 RDSR (always 0x00, never busy).
// Accepted without effect: 0x66/0x99 (reset enable/reset), 0xF0 (Spansion
// software reset), 0xAB (release from deep power down), 0x04 (WRDI).
// Other opcodes (also all program/erase commands): warning, MISO 0xFF. MISO is 0xFF while no data is driven.
#ifndef QSPI_MODEL_H
#define QSPI_MODEL_H

#include <cstdint>
#include <cstdio>
#include <deque>
#include <map>
#include <string>
#include <vector>

#ifndef QSPI_LOG
#define QSPI_LOG(...) do { fprintf(stderr, "[QSPI] " __VA_ARGS__); fputc('\n', stderr); } while (0)
#endif

// ---------------------------------------------------------------------------
// SPI NOR flash (16 MB, 3-byte addressing)
// ---------------------------------------------------------------------------
struct SpiFlash {
    static const uint32_t SIZE = 16u * 1024 * 1024;
    std::vector<uint8_t> mem = std::vector<uint8_t>(SIZE, 0xFF);
    std::vector<uint8_t> id = {0x01, 0x20, 0x18, 0x4D, 0x01, 0x80};   // S25FL128S
    bool selected = false;
    bool garbled = false;       // current command lost clock edges (STARTUPE2)
    uint64_t garbled_cmds = 0;
    // current command
    int nbytes = 0;             // bytes clocked since SS0 fell
    uint8_t op = 0;
    uint32_t addr = 0, start_addr = 0;
    uint32_t data_bytes = 0;    // bytes of the data phase
    // statistics / logging
    std::map<uint8_t, uint64_t> op_count;
    uint64_t commands = 0, read_bytes = 0, warnings = 0, unknown = 0;
    int log_max = 64;           // command log lines (-1 = all)
    uint64_t logged = 0;
    // data phase timing of READ/FAST_READ (E6.2-VS): 'now' is set by the
    // controller model (CPU cycle of the word being shifted); all bytes of one
    // 32-bit transfer word share the cycle of its completion
    uint64_t now = 0;
    uint64_t d_first = 0, d_last = 0;           // current command
    uint64_t rd_big_cmds = 0, rd_big_words = 0, rd_big_span = 0;   // READs with >= 1024 data bytes
    uint64_t rd_max_bytes = 0, rd_max_span = 0;                    // largest READ

    void set_id(const std::string &vendor) {
        if (vendor == "micron") id = {0x20, 0xBA, 0x18, 0x10, 0x00, 0x00};   // MT25QL128
        else id = {0x01, 0x20, 0x18, 0x4D, 0x01, 0x80};                      // S25FL128S
    }
    bool load(const std::vector<uint8_t> &img, uint32_t off) {
        if (off > SIZE || img.size() > SIZE - off) return false;
        std::copy(img.begin(), img.end(), mem.begin() + off);
        return true;
    }
    // accepted without effect (reset, release from deep power down, write disable)
    static bool is_noop(uint8_t o) { return o == 0x66 || o == 0x99 || o == 0xF0 || o == 0xAB || o == 0x04; }
    static const char *op_name(uint8_t o) {
        switch (o) {
        case 0x9F: return "RDID";
        case 0x03: return "READ";
        case 0x0B: return "FAST_READ";
        case 0x05: return "RDSR";
        default:   return is_noop(o) ? "no-op" : "?";
        }
    }
    void cs(bool assert_) {
        if (assert_ == selected) return;
        selected = assert_;
        if (assert_) { nbytes = 0; data_bytes = 0; garbled = false; return; }
        // command end
        if (nbytes == 0) return;
        if (garbled) {
            garbled_cmds++;
            QSPI_LOG("flash: command of %d bytes garbled by lost SCK cycles (STARTUPE2), ignored", nbytes);
            return;
        }
        commands++;
        op_count[op]++;
        if ((op == 0x03 || op == 0x0B) && data_bytes >= 1024) {
            // span between the first and the last data word = (words - 1) word times
            rd_big_cmds++;
            rd_big_words += data_bytes / 4 - 1;
            rd_big_span += d_last - d_first;
            if (data_bytes > rd_max_bytes) { rd_max_bytes = data_bytes; rd_max_span = d_last - d_first; }
        }
        if (op == 0x03 || op == 0x0B) {
            if (nbytes < 4 || (op == 0x0B && nbytes < 5)) {
                warnings++;
                QSPI_LOG("WARNING flash: %s ended during the address/dummy phase (%d bytes)", op_name(op), nbytes);
            }
        }
        if (log_max < 0 || logged < (uint64_t)log_max) {
            logged++;
            if (op == 0x03 || op == 0x0B)
                QSPI_LOG("flash cmd 0x%02x %s addr=0x%06x data=%u bytes, data phase %llu cycles", op, op_name(op),
                         start_addr, data_bytes, (unsigned long long)(data_bytes ? d_last - d_first : 0));
            else
                QSPI_LOG("flash cmd 0x%02x %s, %d bytes incl. opcode", op, op_name(op), nbytes);
            if (log_max >= 0 && logged == (uint64_t)log_max) QSPI_LOG("(further flash commands not logged)");
        }
    }
    // one byte on the bus while SS0 is asserted; returns MISO
    uint8_t xfer(uint8_t mosi) {
        int n = nbytes++;
        if (garbled) return 0xFF;
        if (n == 0) {
            op = mosi;
            if (is_noop(op)) return 0xFF;
            if (op != 0x9F && op != 0x03 && op != 0x0B && op != 0x05) {
                unknown++; warnings++;
                QSPI_LOG("WARNING flash: unknown command 0x%02x", op);
            }
            return 0xFF;
        }
        switch (op) {
        case 0x9F: {
            size_t k = (size_t)n - 1;
            return k < id.size() ? id[k] : 0xFF;
        }
        case 0x05:
            return 0x00;
        case 0x03:
        case 0x0B: {
            if (n <= 3) {
                addr = (addr << 8) | mosi;
                if (n == 3) { addr &= SIZE - 1; start_addr = addr; }
                return 0xFF;
            }
            if (op == 0x0B && n == 4) return 0xFF;       // 8 dummy clocks
            uint8_t v = mem[addr];
            addr = (addr + 1) & (SIZE - 1);              // wraps at the end of the array
            if (data_bytes == 0) d_first = now;
            d_last = now;
            data_bytes++;
            read_bytes++;
            return v;
        }
        default:
            return 0xFF;
        }
    }
};

// ---------------------------------------------------------------------------
// AXI Quad SPI (legacy mode, standard x1, master, FIFO 256)
// ---------------------------------------------------------------------------
struct AxiQspi {
    static const int FIFO = 256;
    enum : uint32_t {
        CR_LOOP = 1u << 0, CR_SPE = 1u << 1, CR_MASTER = 1u << 2, CR_CPOL = 1u << 3, CR_CPHA = 1u << 4,
        CR_TXRST = 1u << 5, CR_RXRST = 1u << 6, CR_MANSS = 1u << 7, CR_INHIBIT = 1u << 8, CR_LSB = 1u << 9,
        SR_RX_EMPTY = 1u << 0, SR_RX_FULL = 1u << 1, SR_TX_EMPTY = 1u << 2, SR_TX_FULL = 1u << 3,
        SR_MODF = 1u << 4, SR_SMS = 1u << 5,
        IS_MODF = 1u << 0, IS_DTR_EMPTY = 1u << 2, IS_DRR_FULL = 1u << 4, IS_DRR_OVR = 1u << 5,
        IS_DRR_NEMPTY = 1u << 8,
    };
    SpiFlash flash;
    // registers
    uint32_t spicr = 0x180, spissr = 0x1, dgier = 0, ipisr = 0, ipier = 0;
    std::deque<uint32_t> txf, rxf;   // FIFO entries = transfer words (8 or 32 bit)
    // shift engine
    bool busy = false;          // a word is being shifted
    uint32_t sh = 0;            // word in the shifter
    uint64_t left = 0;          // cycles until the word is complete
    int bits = 32;              // C_NUM_TRANSFER_BITS: 8 or 32
    bool idle = true;           // no byte shifted in the previous cycle
    // configuration
    uint64_t byte_cycles = 16, start_cycles = 4;
    bool drr_empty_ok = false;
    // statistics
    uint64_t cyc = 0, bytes = 0, first_xfer = 0, last_xfer = 0, drr_reads = 0, dtr_writes = 0;
    uint64_t first_data = 0, last_data = 0;     // cycles of the first/last flash data byte
    uint64_t startup_lost_clocks = 0;           // SCK cycles still swallowed by STARTUPE2
    // cycles with SS0 asserted but no word shifting (TX FIFO empty or the
    // master inhibited): the software did not keep the FIFO filled
    uint64_t ss_idle = 0;
    uint64_t warnings = 0, drr_empty_reads = 0, tx_drops = 0, rx_overruns = 0, nocs_bytes = 0, resets = 0;
    bool warned_mode = false;

    void warn(const char *msg, uint32_t v = 0) {
        warnings++;
        if (warnings <= 50) QSPI_LOG("WARNING axi_quad_spi: %s (0x%08x)", msg, v);
    }
    void reset() {
        spicr = 0x180; spissr = 0x1; dgier = 0; ipisr = 0; ipier = 0;
        txf.clear(); rxf.clear();
        busy = false; idle = true;
        flash.cs(false);
        resets++;
    }
    bool ss_asserted() const {
        if (spissr & 1) return false;
        if (!(spicr & CR_SPE) || !(spicr & CR_MASTER)) return false;
        if (spicr & CR_MANSS) return true;
        return busy;            // automatic: only while shifting
    }
    uint32_t status() const {
        uint32_t s = SR_SMS;
        if (rxf.empty()) s |= SR_RX_EMPTY;
        if ((int)rxf.size() >= FIFO) s |= SR_RX_FULL;
        if (txf.empty()) s |= SR_TX_EMPTY;
        if ((int)txf.size() >= FIFO) s |= SR_TX_FULL;
        return s;
    }
    uint32_t rev_word(uint32_t w) const {
        uint32_t r = 0;
        for (int i = 0; i < bits; i++) if (w & (1u << i)) r |= 1u << (bits - 1 - i);
        return r;
    }
    static uint8_t rev8(uint8_t b) {
        b = (uint8_t)((b & 0xF0) >> 4 | (b & 0x0F) << 4);
        b = (uint8_t)((b & 0xCC) >> 2 | (b & 0x33) << 2);
        return (uint8_t)((b & 0xAA) >> 1 | (b & 0x55) << 1);
    }
    // AXI-Lite read; resp: 0 OKAY, 2 SLVERR
    uint32_t read(uint32_t off, int &resp) {
        resp = 0;
        switch (off & 0xFFFC) {
        case 0x1C: return dgier;
        case 0x20: return ipisr;
        case 0x28: return ipier;
        case 0x60: return spicr;
        case 0x64: return status();
        case 0x6C:
            if (rxf.empty()) {
                drr_empty_reads++;
                warn("DRR read while the RX FIFO is empty");
                if (!drr_empty_ok) resp = 2;
                return 0;
            } else {
                uint32_t w = rxf.front(); rxf.pop_front();
                drr_reads++;
                return w;
            }
        case 0x70: return spissr;
        case 0x74: return txf.empty() ? 0 : (uint32_t)txf.size() - 1;
        case 0x78: return rxf.empty() ? 0 : (uint32_t)rxf.size() - 1;
        case 0x40: case 0x68: warn("read of a write-only register", off); return 0;
        default: return 0;
        }
    }
    void write(uint32_t off, uint32_t v, uint8_t strb) {
        if (strb != 0xF) warn("partial AXI-Lite write (strobe != 0xF)", strb);
        switch (off & 0xFFFC) {
        case 0x1C: dgier = v & 0x80000000u; break;
        case 0x20: ipisr ^= v & 0x1FF; break;
        case 0x28: ipier = v & 0x1FF; break;
        case 0x40:
            if (v == 0x0A) reset();
            else warn("SRR written with a value other than 0x0A", v);
            break;
        case 0x60:
            if ((v & CR_MASTER) == 0 && (v & CR_SPE)) warn("SPE set in slave mode (MASTER=0)", v);
            if (((v >> 3) & 1) != ((v >> 4) & 1) && !warned_mode) {
                warned_mode = true;
                warn("CPOL != CPHA (flash supports modes 0 and 3 only)", v);
            }
            if (v & CR_TXRST) txf.clear();
            if (v & CR_RXRST) rxf.clear();
            spicr = v & 0x39F;                          // bits 5/6 self-clearing
            if (!(spicr & CR_SPE)) { busy = false; }    // SPE=0 aborts the transfer
            update_cs();
            break;
        case 0x68:
            dtr_writes++;
            if ((int)txf.size() >= FIFO) { tx_drops++; warn("DTR write while the TX FIFO is full (byte lost)", v); }
            else txf.push_back(bits == 32 ? v : (v & 0xFF));
            break;
        case 0x70:
            spissr = v & 1;
            update_cs();
            break;
        case 0x6C: case 0x64: case 0x74: case 0x78:
            warn("write to a read-only register", off);
            break;
        default: break;
        }
    }
    void update_cs() { flash.cs(ss_asserted()); }
    bool can_start() const {
        return (spicr & CR_SPE) && (spicr & CR_MASTER) && !(spicr & CR_INHIBIT) && !txf.empty();
    }
    void start_byte(uint64_t extra) {
        sh = txf.front(); txf.pop_front();
        busy = true;
        left = (uint64_t)(bits / 8) * byte_cycles + extra;
        update_cs();
        if (txf.empty() && !(ipisr & IS_DTR_EMPTY)) ipisr |= IS_DTR_EMPTY;
    }
    // one CPU clock
    void tick() {
        cyc++;
        if (busy) {
            if (left > 0) left--;
            if (left == 0) {
                // wire order: MSB first (bits-1 .. 0), LSB first reverses the word
                int nb = bits / 8;
                uint32_t word = (spicr & CR_LSB) ? rev_word(sh) : sh;
                uint32_t rword = 0;
                flash.now = cyc;
                for (int k = nb - 1; k >= 0; k--) {
                    uint8_t mosi = (uint8_t)(word >> (8 * k));
                    uint8_t miso;
                    if (startup_lost_clocks) {
                        // these SCK edges never reach the flash
                        QSPI_LOG("STARTUPE2: %llu of the first SCK cycles not output on CCLK (byte 0x%02x)",
                                 (unsigned long long)(startup_lost_clocks > 8 ? 8 : startup_lost_clocks), mosi);
                        if (ss_asserted()) flash.garbled = true;
                        startup_lost_clocks = startup_lost_clocks > 8 ? startup_lost_clocks - 8 : 0;
                    }
                    if (spicr & CR_LOOP) miso = mosi;
                    else if (ss_asserted()) {
                        uint64_t rb = flash.read_bytes;
                        miso = flash.xfer(mosi);
                        if (flash.read_bytes != rb) {
                            if (!first_data) first_data = cyc;
                            last_data = cyc;
                        }
                    }
                    else { miso = 0xFF; nocs_bytes++; }
                    rword |= (uint32_t)miso << (8 * k);
                }
                if (spicr & CR_LSB) rword = rev_word(rword);
                if ((int)rxf.size() >= FIFO) {
                    rx_overruns++; ipisr |= IS_DRR_OVR;
                    warn("RX FIFO full, received word lost (DRR overrun)", rword);
                } else {
                    rxf.push_back(rword);
                    ipisr |= IS_DRR_NEMPTY;
                    if ((int)rxf.size() >= FIFO) ipisr |= IS_DRR_FULL;
                }
                bytes += nb;
                if (!first_xfer) first_xfer = cyc;
                last_xfer = cyc;
                busy = false;
                // back to back: the next byte follows without a gap and
                // without releasing an automatic slave select
                if (can_start()) { start_byte(0); return; }
                update_cs();
            }
            return;
        }
        if (flash.selected) ss_idle++;
        if (can_start()) {
            start_byte(start_cycles);
            if (left > 1) left--;   // this cycle already counts
        }
    }
    std::string summary() const {
        char b[512];
        snprintf(b, sizeof b,
                 "bytes=%llu (first at %llu, last at %llu), DTR writes=%llu, DRR reads=%llu, flash commands=%llu "
                 "(RDID %llu, READ %llu, FAST_READ %llu, RDSR %llu, unknown %llu), flash data bytes=%llu, "
                 "data phase %llu cycles, soft resets=%llu, warnings=%llu (model) + %llu (flash)",
                 (unsigned long long)bytes, (unsigned long long)first_xfer, (unsigned long long)last_xfer,
                 (unsigned long long)dtr_writes, (unsigned long long)drr_reads,
                 (unsigned long long)flash.commands, (unsigned long long)cnt(0x9F), (unsigned long long)cnt(0x03),
                 (unsigned long long)cnt(0x0B), (unsigned long long)cnt(0x05), (unsigned long long)flash.unknown,
                 (unsigned long long)flash.read_bytes,
                 (unsigned long long)(first_data ? last_data - first_data + 1 : 0), (unsigned long long)resets,
                 (unsigned long long)warnings, (unsigned long long)flash.warnings);
        return b;
    }
    uint64_t cnt(uint8_t op) const {
        auto it = flash.op_count.find(op);
        return it == flash.op_count.end() ? 0 : it->second;
    }
};

#endif // QSPI_MODEL_H
