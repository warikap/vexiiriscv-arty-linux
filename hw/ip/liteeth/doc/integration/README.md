# Integration of LiteEth (`liteeth_axi`) into the SoC

The IP `user.org:user:liteeth_axi:1.0` (LiteEth MAC and MII PHY,
`hw/ip/liteeth`) is a ready-made core. It was verified on the board with
bitstream rev114 (steps E9.3-E9.5). Since E9.7 the Arty design uses AXI
Ethernet Lite again (rev110), and LiteEth stays in the repository for other
designs.

This directory holds the integration differences recorded before the
switch back to Ethernet Lite. They apply to the stage 8 state of the design
(with Ethernet Lite):

| File | Scope |
|---|---|
| `hw-ArtyVexii.patch` | `hw/ArtyVexii`: Makefile (IP repository, `ip` dependency), BD `system.tcl` (export by `write_bd_tcl -no_ip_version`), `eth.xdc`, `timing.xdc`, comments in `arty_vexii.v` |
| `sw-meta.patch` | `sw/dts/arty-vexii.dts`, kernel configuration `arty-vexii.cfg`, BusyBox (`network.cfg`, bbappend), the `arty-network` script |

The patches are documentation, not a ready recipe. Check with `git apply
--check` that they fit the current state before applying them. After a BD
change, recreate the BD and export it with `make bd-export`; the export is
never edited by hand.

## 1. IP and Makefile

- `make -C hw/ip/liteeth ip` packages the IP into `hw/ip/liteeth/repo`
  from the committed netlist `rtl/liteeth_core.v`; no Python is needed.
- In the project Makefile, add `../ip/liteeth/repo` to `IP_REPO_PATHS`.
  `component.xml` must be a dependency of the project and of synthesis
  (see `hw-ArtyVexii.patch`).

## 2. Interrupt: a level PLIC source

- The `irq` output has `SENSITIVITY LEVEL_HIGH`: `writer_irq | reader_irq`,
  i.e. `pending & enable`. RX `available` keeps the line high while a frame
  waits in the status FIFO.
- The Linux 6.6 driver `litex_liteeth` handles one RX frame per call and
  relies on the line staying high. **The line must therefore go to a PLIC
  source with a level gateway.** An edge gateway loses frames.
- In VexiiRiscv (SocGen) source 3 has an edge gateway
  (`--plic-edge-sources=3` in `hw/ip/vexii/gen.args`). LiteEth was
  therefore connected to `irq[4]` (`irq_concat/In2`), and `irq_edge` is a
  constant 0. Device tree: `interrupts = <4>`.

## 3. 64 KiB window and the device tree

- `s_axi`: AXI4-Lite, 32-bit data, 16-bit address. In the BD, assign the
  segment `eth_0/s_axi/reg0` with a size of 64 KiB (at `0x9500_0000` on the
  Arty).
- Window map (details in `../E9.1.md`, section 4):

| Offset | Contents | `reg-names` |
|---|---|---|
| `0x0800` | PHY: `crg_reset` (unused), `mdio_w`, `mdio_r` (MDIO bit-bang) | `mdio` |
| `0x1000` | MAC CSRs (0x00-0x40, matching `LITEETH_*` of the 6.6 driver) | `mac` |
| `0x8000` | 4 RX slots x 0x800, followed by 2 TX slots x 0x800 (up to `0xAFFF`) | `buffer` |

- Device tree node (base `0x9500_0000`):

```
eth0: ethernet@95001000 {
	compatible = "litex,liteeth";
	reg = <0x95001000 0x100>, <0x95000800 0x100>, <0x95008000 0x3000>;
	reg-names = "mac", "mdio", "buffer";
	litex,rx-slots = <4>;
	litex,tx-slots = <2>;
	litex,slot-size = <0x800>;
	interrupt-parent = <&plic>;
	interrupts = <4>;
	local-mac-address = [...];
};
```

- The slot counts and size must match the IP parameters `RX_SLOTS`,
  `TX_SLOTS` and `SLOT_SIZE` (read-only, taken from
  `rtl/liteeth_core.csr.csv`). The driver places the TX slots directly
  after the RX slots in the `buffer` region.
- `phy-handle` and an MDIO subnode are descriptive only; the 6.6 driver has
  no MDIO bus.

## 4. MII clocks: `create_clock` in the board XDC

The IP does not create clocks. Create them on the PHY ports in the board
XDC (here `eth.xdc`):

```
create_clock -name eth_rx_clk -period 40.000 [get_ports eth_rx_clk]
create_clock -name eth_tx_clk -period 40.000 [get_ports eth_tx_clk]
```

- Do **not** add `set_clock_groups -asynchronous` between the MII clocks and
  `aclk` (`ui_clk`). It would override the `max_delay` constraints of the IP
  XDC (TIMING-24). An asynchronous group `eth_rx_clk` <-> `eth_tx_clk` is
  fine, the core has no paths between those clocks.
- Remove the board level `set_max_delay` aclk <-> MII constraints known from
  Ethernet Lite; the IP XDC provides them.
- The MII I/O delays (RXD/RX_DV sampled, TXD/TX_EN launched on the rising
  edge of the clock after the BUFG) are the same as for Ethernet Lite.
  `eth_crs`, `eth_col`, `eth_mdc`, `eth_mdio` and `eth_rstn` get false
  paths: MDIO is a bit-bang from CSRs on `aclk` and `phy_rst_n` is an `aclk`
  register.
- MII TX_CLK and RX_CLK go through a BUFG in the wrapper (two BUFGs per IP).

## 5. IP XDC (`src/liteeth_axi.xdc`)

The file is packaged with the IP as an XDC scoped to the instance and
processed LATE, after the user XDC. It contains:
- `set_max_delay -datapath_only 10` between the `aclk` clock and the
  MII-clocked cells inside the IP, in both directions. The constraint is on
  cells, not clocks, otherwise it would cover paths outside the IP
  (TIMING-54). The constant 10 ns assumes `aclk` <= 100 MHz.
- `set_false_path` to the PRE pins of the `eth_tx`/`eth_rx` reset
  synchronizers (`ars_ff1`/`ars_ff2`).
- Waivers CDC-10 and CDC-12 (`-to` the 4 PRE pins) and LUTAR-1 (the LUT and
  the 4 PRE pins). Since E9.7 the LUTAR-1 waiver covers only the violation
  inside the IP, see `../E9.1.md`, section 13.

Check in the target design (routed DCP):

```
report_methodology -no_waivers -checks LUTAR-1   ;# LUTAR-1 of the IP + violations outside it
report_methodology -checks LUTAR-1               ;# only the violations outside the IP remain
report_waivers                                   ;# LUTAR-1#*, USER liteeth_axi: USED_CNT = 4
report_cdc -details                              ;# CDC-10 x4, CDC-12 x4 waived, 0 Critical
report_exceptions -write_merged_exceptions       ;# max_delay only on eth_0 cells
```

## 6. Kernel and system

- Kernel configuration: `CONFIG_NET_VENDOR_LITEX=y` and
  `CONFIG_LITEX_LITEETH=y`. No `CONFIG_XILINX_EMACLITE`; `CONFIG_PHYLIB` and
  `CONFIG_DP83848_PHY` are not needed.
- Probe message: `liteeth 95001000.ethernet eth0: irq N slots: tx 2 rx 4
  size 2048`.
- `operstate` is `unknown`, not `up`. Boot scripts must not wait for
  `Link is Up` (see `arty-network` in `sw-meta.patch`).
- The CSR `crg_reset` (`0x800`) **must not be used**: it desynchronizes the
  CDC FIFOs (defect D4 in `../E9.1.md`). Neither the 6.6 driver nor the
  boot ROM writes it.

## 7. Known limitations

- **No link status.** The 6.6 driver does not use MDIO, so after `up`
  carrier = 1 always and `operstate` = `unknown`; no speed or duplex
  information, and a pulled cable is invisible to the kernel. The DP83848J
  works with its strap settings (autonegotiation). The MDIO registers can be
  bit-banged from user space.
- **No MAC address filter.** The core accepts every frame and the network
  stack filters them, so multicast and flooded foreign unicast reach the
  CPU. On the board this gave about 300 `rx_dropped` per session versus
  about 20 with Ethernet Lite.
- **The driver copies byte by byte.** Frames are copied through MMIO
  without DMA (`memcpy_fromio/toio`). A slot is 4 B aligned and `skb->data`
  is 2 mod 4 (`NET_IP_ALIGN`), so the RISC-V `memcpy` falls back to byte
  `lb`/`sb` copies. One RX frame is handled per interrupt.
- The driver keeps no CRC or multicast counters. Bad frames are dropped by
  the hardware (`writer_errors`).
- Empty areas of the window: `0xB000-0xFFFF` return OKAY and 0xFFFFFFFF
  after about 1028 cycles; there is no SLVERR (D3).
- Resources (rev114, full design): eth module 810 LUT / 695 FF / 4 BRAM
  tiles, versus 637 / 670 / 4 for Ethernet Lite.

## 8. Comparison with Ethernet Lite

Measured on the board (rev110 with Ethernet Lite versus rev114 with
LiteEth, same Linux image apart from the driver; see RESULTS.md in the
repository root):
- TCP throughput is 7-11% lower (wget of 10 MB: 1.03-1.06 MB/s versus
  1.15-1.18 MB/s);
- about 12% fewer interrupts per MB;
- a DHCP renew after down/up takes 1.0 s instead of 3.2-3.8 s, because the
  PHY is not reset;
- the design has +177 LUTs and +24 FFs with the same BRAM count.
