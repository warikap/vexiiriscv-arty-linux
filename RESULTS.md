# Results

Measurements on the Digilent Arty A7-35 (`xc7a35ticsg324-1L`, speed grade
-1L), Vivado 2024.2, at every stage of the project. Times were taken with
host timestamps on the serial console (500000 baud) unless stated
otherwise. CPU benchmarks (Dhrystone, CoreMark) and the VexiiRiscv
configuration study are in [riscv-softcore-bench](https://github.com/warikap/riscv-softcore-bench).

Notation: steps are named `E<stage>.<step>` and bitstreams `revNNN` in the
comments and notes of this repository.

| Stage | Steps | Bitstreams | Content |
|---|---|---|---|
| 0 | E0.x | | Vivado flow, constraints |
| 1 | E1.x | | VexiiRiscv generation, IP, first simulation, timing gate |
| 2-3 | E2.x, E3.x | rev100-rev101 | boot ROM, block design, first bitstream, board test |
| 4-5 | E4.x, E5.x | rev101 | OpenSBI, Yocto, Linux, 500000 baud console |
| 6 | E6.x | rev102-rev103 | AXI Quad SPI (step E6.1, committed in stage 7), QSPI boot, segmented images |
| 7 | E7.x | rev106-rev108 | Ethernet Lite, PLIC edge gateway, networking |
| 8 | E8.x | rev109-rev110 | benchmarks, configuration E2 of the CPU |
| 9 | E9.x | rev111-rev114 | LiteEth IP (evaluated, design back on Ethernet Lite) |
| 10 | E10.x | rev116-rev118 | soft SoC reset, reboot, SSH |

## Final state (stage 10, rev118)

| Item | Value |
|---|---|
| Power-on (FPGA configuration from flash) -> login prompt | 10.6 s |
| Reset button -> login prompt | 9.6 s |
| `reboot` command -> login prompt | 12.6-12.7 s (9.6 s from `Restarting system`) |
| Jump to OpenSBI -> login prompt | 6.7 s |
| QSPI image load (6 810 184 B, 2 segments) | 2.69 s |
| UART image load (6.4 MB, 500000 baud) | about 126 s |
| SSH server listening after the login prompt | 5.3-5.9 s |
| Dhrystone / CoreMark | 1.437 DMIPS/MHz (116.8 DMIPS), 2.862 CoreMark/MHz (232.5) |
| Network (wget of 10 MB) | about 1.17 MB/s |
| `scp -O` 10 MiB (host -> board / board -> host) | 0.12 / 0.55 MB/s |
| FPGA resources | 12 400 LUT (59.6%), 11 690 FF, 21 of 50 BRAM tiles, 4 DSP |
| Timing at 81.25 MHz | WNS +0.327 ns (QSPI -> STARTUPE2), WHS +0.026 ns; worst CPU path +0.903 ns (late ALU -> fetch) |

## Boot times

| Stage (bitstream) | Load path, size | Load time | Jump -> login | Reset -> login | Power-on -> login |
|---|---|---|---|---|---|
| 4-5 (rev101), 1 Mbaud | UART, flat 10.2 MB | 102.5 s | 8.33 s | | |
| 4-5 (rev101), 500 kbaud | UART, flat 10.2 MB | 204.8 s | 8.4 s | | |
| 6 (rev103) | UART, 2 segments, 6.3 MB | 126.2 s | 8.44 s | 135.2 s | |
| 6 (rev103) | QSPI, 6.3 MB | 2.49 s (2470 KB/s) | 8.44 s | 11.33 s | 12.43 s |
| 7 (rev108), network | QSPI, 6.4 MB | 2.55 s | 9.39 s | 12.33 s | 13.41 s |
| 8 (rev110), CPU E2 | QSPI, 6.4 MB | 2.55 s | 5.97-6.00 s | 8.71 s | 9.78 s |
| 10 (rev118), SSH | QSPI, 6.8 MB | 2.69 s | 6.71 s | 9.58 s | 10.63 s |

- The boot ROM prints its banner 22 ms after a reset and about 1.1 s
  after the start of the FPGA configuration from the flash.
- Segmented images (stage 6) skip the 3.7 MB of zeros between OpenSBI and
  the Linux payload in the flat `fw_payload.bin`; the QSPI copy runs at
  the SPI limit (128 CPU cycles per 32-bit word, SCK = 20.3 MHz).
- Stage 7 added about 1 s to the init scripts (volatile directories,
  network start); the faster CPU of stage 8 cut the kernel and user space
  part by 36%; stage 10 added 0.7 s (larger initramfs with dropbear).
- The DDR test of the boot ROM (1 MB) takes 374 ms with the stage 7 CPU
  and 140 ms with configuration E2.
- `time ls -R /` (initramfs, page cache cold): 11.3 s at stage 4-5, 6.06 s
  at stage 8.

## Console and UART

- Boot ROM UART transfer (stage 3, 1 Mbaud): 96.5 KB/s, 98.8% of the line
  rate, no overrun or CRC error with 1.5 and 2 MiB images.
- Linux console at 1 Mbaud lost characters of fast pastes (16-byte FIFO of
  the 16550 against the interrupt latency of Linux); the whole boot was
  moved to 500000 baud (divisor 10 at 81.25 MHz = 507812 baud, +1.56%).
  Long fast pastes can still lose characters at 500000 baud (2-4% of a
  continuous 1500-byte paste, from about 64-128 bytes on); paced input is
  reliable.

## Network

Throughput with busybox tools on the board and a PC on the same switch
(100 Mbit/s full duplex):

| Metric | Ethernet Lite, stage 7 CPU (rev108) | Ethernet Lite, CPU E2 (rev110) | LiteEth, CPU E2 (rev114) |
|---|---|---|---|
| ping to the gateway, rtt | 2.50 ms | 2.25 ms | 2.40 ms |
| `nc` board -> host | 0.389 MB/s | 0.522 MB/s | 0.475 MB/s |
| `nc` host -> board | 0.726 MB/s | 0.975 MB/s | 0.897 MB/s |
| `wget` 10 MB | 0.908 MB/s | 1.147-1.183 MB/s | 1.042 MB/s |
| 300 s soak | 0.695 MB/s | 0.938-0.957 MB/s | 0.880 MB/s |
| CPU time per MB (`wget`) | | 0.83 s | 0.93 s |
| `ip link` down/up x10, DHCP renew | 10/10 | 10/10 | 10/10 (renew 1.0 s) |
| Ethernet module LUT / FF / BRAM tiles | 637 / 670 / 4 | 637 / 670 / 4 | 810 / 695 / 4 |

- The CPU is the bottleneck in every case (idle 0-2%: about 50% system and
  40% softirq). Most of the time goes to the TCP/IP stack (software
  checksums, one interrupt per frame); copying the frames over the bus
  takes only about 4-15%.
- The 2.1x faster CPU of stage 8 gave +30-36% network throughput.
- LiteEth (stage 9) was 7-11% slower than Ethernet Lite: the Linux 6.6
  driver copies frames byte by byte (2 mod 4 alignment), and LiteEth has no
  MAC address filter. It also reports no link state (no MDIO in the
  driver). The design therefore stays on Ethernet Lite; LiteEth is kept as
  a verified IP core (`hw/ip/liteeth`).
- A real improvement would need a MAC with DMA and checksum offload.
- The board boots without a cable; DHCP completes about 4.6 s after the
  cable is plugged in.

## FPGA resources and timing per stage

Routed full design, xc7a35t (20 800 LUT, 41 600 FF, 50 BRAM tiles, 90 DSP):

| Stage | Bitstream | Change | LUT | FF | BRAM tiles | DSP | WNS / WHS [ns] |
|---|---|---|---|---|---|---|---|
| 2-3 | rev100 | first bitstream (UART-Lite) | 10 054 | 9 270 | 12 | 4 | +1.310 / +0.023 |
| 2-3 | rev101 | AXI UART16550, ROM out of the BD | 10 273 | 9 459 | 12 | 4 | +1.310 / +0.012 |
| 6 (7) | rev102/103 | AXI Quad SPI (block design committed in stage 7) | 10 911 | 10 303 | 13 | 4 | +0.450 / +0.008 |
| 7 | rev106 | AXI Ethernet Lite | 11 585 | 10 973 | 17 | 4 | +0.516 / +0.012 |
| 7 | rev108 | PLIC edge gateway | 11 589 | 10 976 | 17 | 4 | +0.674 / +0.016 |
| 8 | rev110 | CPU configuration E2 | 12 408 | 11 669 | 21 | 4 | +0.429 / +0.019 |
| 9 | rev114 | LiteEth instead of Ethernet Lite (not kept) | 12 585 | 11 693 | 21 | 4 | +0.535 / +0.008 |
| 10 | rev118 | soft SoC reset | 12 400 | 11 690 | 21 | 4 | +0.327 / +0.026 |

- All builds: 0 critical warnings, one clock domain for the SoC
  (`ui_clk`); clock crossings only inside the MIG, at the MII interface
  and on the soft reset path (all constrained or synchronized).
- From stage 6 on the worst path of the design is QSPI -> STARTUPE2 (an
  I/O timing constraint of the flash clock); the worst CPU path from rev110
  on is the late ALU -> fetch path: +0.429 ns in rev110, +0.903 ns in
  rev118 (same core netlist, different placement).
- CPU core alone (out of context, 81.25 MHz): 4 029 slice LUT and
  WNS +3.139 ns at stage 1; 4 834 slice LUT and WNS +1.131 ns for
  configuration E2 (stage 8). In the full design the core uses 4 777 LUT
  (286 LUTRAM), 4 574 FF, 8 BRAM tiles and 4 DSP (rev118).
- Stage 8 hit a register file implementation bug: Vivado mapped the
  asynchronous-read register file to a RAMB18 with the read address
  register absorbed (Synth 8-6430), which returns stale data on a
  read/write collision. RTL simulation passed, the board did not boot
  (rev109). The register file is now forced into distributed RAM and
  `synth_check` stops the build if it happens again.

## Simulation

- `make -C hw/sim test`: 17 test groups (boot ROM, UART load and negative
  cases, QSPI boot and fallbacks, segmented images, PLIC level and edge
  gateways, timer, AXI write-before-address ordering with jitter); about
  290 checks, all passing, also with random bus jitter.
- `make -C hw/sim test-opensbi`: OpenSBI with an S-mode test payload (SBI
  2.0, timer, IPI, HSM, rfence, misaligned access), 4 bus variants.
- `make -C hw/sim test-reboot`: SBI reboot -> soft reset -> second boot
  from the flash model; `test-srst-rtl` checks the reset pulse of the top
  level (1.311 ms, no double reset).
- `make -C hw/sim test-liteeth`: LiteEth IP, 6 configurations.
