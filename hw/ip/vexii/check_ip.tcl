###################################################################
#
# Sanity check of the packaged vexii_axi IP (no synthesis).
#
# Usage: vivado -mode batch -nojournal -nolog -source check_ip.tcl
#        (run from build/, see Makefile target 'ip-check')
#
# Builds an in-memory block design: vexii_axi with m_axi_mem connected
# directly (no interconnect, as to the MIG) to an AXI4 BRAM controller
# at 0x8000_0000, and m_axi_periph directly to an AXI4-Lite BRAM
# controller at 0x0. Checks interface inference and parameters, the
# master address spaces, then runs validate_bd_design.
#
###################################################################

set script_dir [file normalize [file dirname [info script]]]
set repo_dir   [file join $script_dir repo]
set part       xc7a35ticsg324-1L
set vlnv       user.org:user:vexii_axi:1.0

create_project -in_memory -part $part
set_property ip_repo_paths [list $repo_dir] [current_project]
update_ip_catalog -rebuild

if {[get_ipdefs -quiet $vlnv] eq ""} {
    error "IP $vlnv not found in catalog ($repo_dir)"
}
puts "CHECK: IP in catalog: [get_property DISPLAY_NAME [get_ipdefs $vlnv]]"

create_bd_design check_bd

#------------------------------------------------------------------
# Clock / reset / interrupts (single clock domain, 81.25 MHz)
#------------------------------------------------------------------
set clk  [create_bd_port -dir I -type clk -freq_hz 81250000 clk]
set rstn [create_bd_port -dir I -type rst rstn]
set_property CONFIG.POLARITY ACTIVE_LOW $rstn
set_property CONFIG.ASSOCIATED_RESET rstn $clk

set cpu [create_bd_cell -type ip -vlnv $vlnv cpu]

set zero [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 irq_zero]
set_property -dict [list CONFIG.CONST_VAL 0 CONFIG.CONST_WIDTH 31] $zero
connect_bd_net [get_bd_pins irq_zero/dout] [get_bd_pins cpu/irq]

#------------------------------------------------------------------
# BRAM stubs, direct connections
#------------------------------------------------------------------
foreach {name proto} {ram AXI4 rom AXI4LITE} {
    set ctrl [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_bram_ctrl:4.1 ${name}_ctrl]
    set_property -dict [list CONFIG.SINGLE_PORT_BRAM 1 CONFIG.DATA_WIDTH 32 CONFIG.PROTOCOL $proto] $ctrl
    create_bd_cell -type ip -vlnv xilinx.com:ip:blk_mem_gen:8.4 ${name}_mem
    connect_bd_intf_net [get_bd_intf_pins ${name}_ctrl/BRAM_PORTA] [get_bd_intf_pins ${name}_mem/BRAM_PORTA]
}
connect_bd_intf_net [get_bd_intf_pins cpu/m_axi_mem]    [get_bd_intf_pins ram_ctrl/S_AXI]
connect_bd_intf_net [get_bd_intf_pins cpu/m_axi_periph] [get_bd_intf_pins rom_ctrl/S_AXI]

set cells [get_bd_cells {cpu ram_ctrl rom_ctrl}]
connect_bd_net $clk  [get_bd_pins -filter {TYPE == clk && DIR == I} -of_objects $cells]
connect_bd_net $rstn [get_bd_pins -filter {TYPE == rst && DIR == I} -of_objects $cells]

#------------------------------------------------------------------
# Interface / parameter checks
#------------------------------------------------------------------
proc expect_eq {what got want} {
    puts "CHECK: $what = $got"
    if {![string equal -nocase $got $want]} { error "$what is $got, expected $want" }
}

foreach {pin proto} {m_axi_mem AXI4 m_axi_periph AXI4LITE} {
    set p [get_bd_intf_pins cpu/$pin]
    expect_eq "$pin MODE"     [get_property MODE $p] Master
    expect_eq "$pin PROTOCOL" [get_property CONFIG.PROTOCOL $p] $proto
    foreach c {DATA_WIDTH ADDR_WIDTH ID_WIDTH MAX_BURST_LENGTH READ_WRITE_MODE
               HAS_LOCK HAS_CACHE HAS_PROT HAS_QOS HAS_REGION SUPPORTS_NARROW_BURST} {
        puts "CHECK: $pin CONFIG.$c = [get_property CONFIG.$c $p]"
    }
}
expect_eq "m_axi_mem ID_WIDTH"         [get_property CONFIG.ID_WIDTH [get_bd_intf_pins cpu/m_axi_mem]] 4
expect_eq "m_axi_mem MAX_BURST_LENGTH" [get_property CONFIG.MAX_BURST_LENGTH [get_bd_intf_pins cpu/m_axi_mem]] 16

foreach {pin type} {aclk clk aresetn rst irq intr} {
    expect_eq "pin $pin TYPE" [get_property TYPE [get_bd_pins cpu/$pin]] $type
}
set irq [get_bd_pins cpu/irq]
puts "CHECK: irq LEFT=[get_property LEFT $irq] RIGHT=[get_property RIGHT $irq]"
# level gateways only in the VexiiRiscv PLIC, see package_ip.tcl
expect_eq "irq SENSITIVITY" [get_property CONFIG.SENSITIVITY $irq] LEVEL_HIGH

#------------------------------------------------------------------
# Addressing: RAM @0x8000_0000 via m_axi_mem, ROM @0x0 via m_axi_periph
#------------------------------------------------------------------
foreach {as seg off rng} {m_axi_mem ram_ctrl 0x80000000 64K m_axi_periph rom_ctrl 0x00000000 32K} {
    set space [get_bd_addr_spaces cpu/$as]
    set rng_as [get_property RANGE $space]
    puts "CHECK: space $as RANGE = $rng_as"
    if {[expr {wide($rng_as)}] != 0x100000000} { error "space $as range is $rng_as, expected 4G" }
    assign_bd_address -offset $off -range $rng -target_address_space $space \
        [get_bd_addr_segs ${seg}/S_AXI/Mem0]
}
foreach as {m_axi_mem m_axi_periph} {
    foreach s [get_bd_addr_segs -of_objects [get_bd_addr_spaces cpu/$as]] {
        puts "CHECK: space $as: [get_property NAME $s] offset=[get_property OFFSET $s] range=[get_property RANGE $s]"
    }
}

validate_bd_design
puts "CHECK: validate_bd_design OK"

close_project
