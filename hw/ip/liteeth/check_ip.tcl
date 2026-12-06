###################################################################
#
# Sanity check of the packaged liteeth_axi IP (no synthesis).
#
# Usage: vivado -mode batch -nojournal -nolog -source check_ip.tcl
#        (run from build/, see Makefile target 'ip-check')
#
# Builds an in-memory block design like the target system: liteeth_axi
# driven directly by an external AXI4-Lite master port,
# MII and MDIO as external interface ports (as eth_0 of the system BD),
# irq to an external interrupt port. Checks the interfaces, their
# parameters, the 64 KiB address segment and the read-only slot
# parameters, then runs validate_bd_design.
#
###################################################################

set script_dir [file normalize [file dirname [info script]]]
set repo_dir   [file join $script_dir repo]
set part       xc7a35ticsg324-1L
set vlnv       user.org:user:liteeth_axi:1.0

create_project -in_memory -part $part
set_property ip_repo_paths [list $repo_dir] [current_project]
update_ip_catalog -rebuild

if {[get_ipdefs -quiet $vlnv] eq ""} {
    error "IP $vlnv not found in catalog ($repo_dir)"
}
puts "CHECK: IP in catalog: [get_property DISPLAY_NAME [get_ipdefs $vlnv]]"

create_bd_design check_bd

proc expect_eq {what got want} {
    puts "CHECK: $what = $got"
    if {![string equal -nocase $got $want]} { error "$what is $got, expected $want" }
}

#------------------------------------------------------------------
# Clock / reset (single clock domain, 81.25 MHz), AXI4-Lite master
#------------------------------------------------------------------
set clk  [create_bd_port -dir I -type clk -freq_hz 81250000 clk]
set rstn [create_bd_port -dir I -type rst rstn]
set_property CONFIG.POLARITY ACTIVE_LOW $rstn

# external AXI4-Lite master (a slave port of the design)
set_property CONFIG.ASSOCIATED_RESET rstn $clk
set m [create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:aximm_rtl:1.0 S_AXI]
set_property -dict [list CONFIG.PROTOCOL AXI4LITE CONFIG.DATA_WIDTH 32 CONFIG.ADDR_WIDTH 32 \
    CONFIG.FREQ_HZ 81250000 CONFIG.HAS_PROT 0] $m
set_property CONFIG.ASSOCIATED_BUSIF S_AXI $clk

set eth [create_bd_cell -type ip -vlnv $vlnv eth_0]
connect_bd_intf_net $m [get_bd_intf_pins eth_0/s_axi]
connect_bd_net $clk  [get_bd_pins eth_0/aclk]
connect_bd_net $rstn [get_bd_pins eth_0/aresetn]

#------------------------------------------------------------------
# MII / MDIO / interrupt as in the system BD (eth_0 of rev110)
#------------------------------------------------------------------
set mii  [create_bd_intf_port -mode Master -vlnv xilinx.com:interface:mii_rtl:1.0 MII]
set mdio [create_bd_intf_port -mode Master -vlnv xilinx.com:interface:mdio_rtl:1.0 MDIO]
connect_bd_intf_net [get_bd_intf_pins eth_0/MII]  $mii
connect_bd_intf_net [get_bd_intf_pins eth_0/MDIO] $mdio
set irq [create_bd_port -dir O -type intr eth_irq]
connect_bd_net [get_bd_pins eth_0/irq] $irq

#------------------------------------------------------------------
# Interface / parameter checks
#------------------------------------------------------------------
set p [get_bd_intf_pins eth_0/s_axi]
expect_eq "s_axi MODE"       [get_property MODE $p] Slave
expect_eq "s_axi PROTOCOL"   [get_property CONFIG.PROTOCOL $p] AXI4LITE
expect_eq "s_axi DATA_WIDTH" [get_property CONFIG.DATA_WIDTH $p] 32
expect_eq "s_axi ADDR_WIDTH" [get_property CONFIG.ADDR_WIDTH $p] 16
expect_eq "MII VLNV"  [get_property VLNV [get_bd_intf_pins eth_0/MII]]  xilinx.com:interface:mii_rtl:1.0
expect_eq "MDIO VLNV" [get_property VLNV [get_bd_intf_pins eth_0/MDIO]] xilinx.com:interface:mdio_rtl:1.0
foreach {pin type} {aclk clk aresetn rst irq intr} {
    expect_eq "pin $pin TYPE" [get_property TYPE [get_bd_pins eth_0/$pin]] $type
}
expect_eq "irq SENSITIVITY" [get_property CONFIG.SENSITIVITY [get_bd_pins eth_0/irq]] LEVEL_HIGH
expect_eq "RX_SLOTS"  [get_property CONFIG.RX_SLOTS  $eth] 4
expect_eq "TX_SLOTS"  [get_property CONFIG.TX_SLOTS  $eth] 2
expect_eq "SLOT_SIZE" [get_property CONFIG.SLOT_SIZE $eth] 2048
foreach port [get_bd_ports -of_objects [get_bd_intf_ports MII]] {
    puts "CHECK: MII port [get_property NAME $port] DIR=[get_property DIR $port]"
}

#------------------------------------------------------------------
# Addressing: 64 KiB at 0x9500_0000 (eth_0 of the system)
#------------------------------------------------------------------
set seg [get_bd_addr_segs eth_0/s_axi/reg0]
expect_eq "segment range" [expr {[get_property RANGE $seg]}] 65536
assign_bd_address -offset 0x95000000 -range 64K -target_address_space [get_bd_addr_spaces S_AXI] $seg
foreach s [get_bd_addr_segs -of_objects [get_bd_addr_spaces S_AXI]] {
    puts "CHECK: segment [get_property NAME $s] offset=[get_property OFFSET $s] range=[get_property RANGE $s]"
}

validate_bd_design
puts "CHECK: validate_bd_design OK"
expect_eq "eth_irq SENSITIVITY (propagated)" [get_property CONFIG.SENSITIVITY $irq] LEVEL_HIGH

close_project
