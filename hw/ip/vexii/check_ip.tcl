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
# master address spaces, then runs validate_bd_design. Finally the
# interrupt routing checks of bd/bd.tcl (irq / irq_edge) are exercised
# in small designs, including cases that must be rejected.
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
connect_bd_net [get_bd_pins irq_zero/dout] [get_bd_pins cpu/irq] [get_bd_pins cpu/irq_edge]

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
# level sources on irq, rising edge sources on irq_edge, see package_ip.tcl
expect_eq "irq SENSITIVITY" [get_property CONFIG.SENSITIVITY $irq] LEVEL_HIGH
expect_eq "pin irq_edge TYPE" [get_property TYPE [get_bd_pins cpu/irq_edge]] intr
expect_eq "irq_edge SENSITIVITY" [get_property CONFIG.SENSITIVITY [get_bd_pins cpu/irq_edge]] EDGE_RISING
expect_eq "PLIC_EDGE_SOURCES" [get_property CONFIG.PLIC_EDGE_SOURCES [get_bd_cells cpu]] 3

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

#------------------------------------------------------------------
# bd/bd.tcl: interrupt routing cases. One source (a block design port of
# type intr with the given SENSITIVITY) on bit <bit> of irq or irq_edge
# through an xlconcat {zeros, source, zeros}; validate_bd_design must pass
# (expect ok) or fail (expect error; the hook ERROR then appears in the
# log, which is expected) with PLIC_EDGE_SOURCES = 3.
#------------------------------------------------------------------
proc irq_case {name port bit sens expect} {
    create_bd_design $name
    set cpu [create_bd_cell -type ip -vlnv user.org:user:vexii_axi:1.0 cpu]
    set clk  [create_bd_port -dir I -type clk -freq_hz 81250000 clk]
    set rstn [create_bd_port -dir I -type rst rstn]
    set_property CONFIG.POLARITY ACTIVE_LOW $rstn
    connect_bd_net $clk  [get_bd_pins cpu/aclk]
    connect_bd_net $rstn [get_bd_pins cpu/aresetn]
    set src [create_bd_port -dir I -type intr src]
    set_property CONFIG.SENSITIVITY $sens $src
    set cat [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 cat]
    set_property -dict [list CONFIG.NUM_PORTS 3 CONFIG.IN0_WIDTH [expr {$bit - 1}] \
        CONFIG.IN1_WIDTH 1 CONFIG.IN2_WIDTH [expr {31 - $bit}]] $cat
    set z0 [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 z0]
    set_property -dict [list CONFIG.CONST_VAL 0 CONFIG.CONST_WIDTH [expr {$bit - 1}]] $z0
    set z2 [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 z2]
    set_property -dict [list CONFIG.CONST_VAL 0 CONFIG.CONST_WIDTH [expr {31 - $bit}]] $z2
    set zo [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 zo]
    set_property -dict [list CONFIG.CONST_VAL 0 CONFIG.CONST_WIDTH 31] $zo
    connect_bd_net [get_bd_pins z0/dout] [get_bd_pins cat/In0]
    connect_bd_net $src [get_bd_pins cat/In1]
    connect_bd_net [get_bd_pins z2/dout] [get_bd_pins cat/In2]
    set other [expr {$port eq "irq" ? "irq_edge" : "irq"}]
    connect_bd_net [get_bd_pins cat/dout] [get_bd_pins cpu/$port]
    connect_bd_net [get_bd_pins zo/dout] [get_bd_pins cpu/$other]
    set rc [catch {validate_bd_design} err]
    if {$expect eq "ok"} {
        if {$rc} { error "irq case $name: validation failed: $err" }
        puts "CHECK: irq case $name ($sens on $port\[$bit\]): validated"
    } else {
        if {!$rc} { error "irq case $name ($sens on $port\[$bit\]): validation passed, expected an error" }
        puts "CHECK: irq case $name ($sens on $port\[$bit\]): rejected as expected"
    }
    close_bd_design [current_bd_design]
}
irq_case case_edge_ok   irq_edge 3 EDGE_RISING ok
irq_case case_level_ok  irq      2 LEVEL_HIGH  ok
irq_case case_edge_irq  irq      3 EDGE_RISING error
irq_case case_level_3   irq      3 LEVEL_HIGH  error
irq_case case_edge_2    irq_edge 2 EDGE_RISING error
irq_case case_level_on_edge irq_edge 3 LEVEL_HIGH error

close_project
