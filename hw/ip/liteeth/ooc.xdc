## Out-of-context clocks of liteeth_axi (make ooc only; in the system the
## clocks come from the MIG (ui_clk) and the top-level XDC (MII clocks)).
## aclk: MIG ui_clk 81.25 MHz. mii_tx_clk / mii_rx_clk: 25 MHz from the PHY
## (100 Mbit/s MII), asynchronous to each other and to aclk; the CDC
## bounds come from src/liteeth_axi.xdc, read after this file.
create_clock -name ui_clk     -period 12.308 [get_ports aclk]
create_clock -name eth_tx_clk -period 40.000 [get_ports mii_tx_clk]
create_clock -name eth_rx_clk -period 40.000 [get_ports mii_rx_clk]
set_clock_groups -name eth_mii_async -asynchronous \
    -group [get_clocks eth_rx_clk] -group [get_clocks eth_tx_clk]
