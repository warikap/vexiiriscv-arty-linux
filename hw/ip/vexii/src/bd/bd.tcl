###################################################################
#
# Block design hooks of vexii_axi (packaged as the IP's
# xilinx_blockdiagram file set, see package_ip.tcl).
#
# The PLIC of VexiiRiscv has level gateways (PlicGatewayActiveHigh),
# which ignore their source between claim and complete, so a pulse
# arriving then is lost; only the sources listed in the read-only IP
# parameter PLIC_EDGE_SOURCES (SocGen --plic-edge-sources, patch
# 0001-plic-edge-sources) have rising edge gateways, which remember
# such an edge. Interrupts therefore enter on two ports, ORed per bit
# into the PLIC sources (bit n = source n, ports [31:1]):
#   irq       level sources, every driven bit must be LEVEL_HIGH and
#             must not be an edge gateway source;
#   irq_edge  edge sources, every driven bit must be EDGE_RISING and
#             must be an edge gateway source.
#
# The SENSITIVITY of both ports is propagated from the driver, like the
# interrupt inputs of the Xilinx cores; an xlconcat reports one value
# per typed input bit and one NULL per constant input port, so the
# string cannot be mapped to bit positions. The bit positions of the
# driven (non-constant) bits are found by following the net instead:
# through xlconcat inputs (IN<i>_WIDTH), xlconstant 0 drives nothing,
# any other driver drives every bit of the pin.
#
###################################################################

# offsets (0 = pin LSB) of the bits of a net-driven input pin that are
# driven by something else than a constant 0
proc vexii_driven_bits {pin width} {
    set net [get_bd_nets -quiet -of_objects $pin]
    if {$net eq ""} {
        return {}
    }
    set drv [get_bd_pins -quiet -of_objects $net -filter {DIR == O}]
    if {$drv eq ""} {
        # driven by a block design port (or not at all): every bit
        if {[get_bd_ports -quiet -of_objects $net] eq ""} {
            return {}
        }
        set all {}
        for {set i 0} {$i < $width} {incr i} { lappend all $i }
        return $all
    }
    set cell [get_bd_cells -of_objects [lindex $drv 0]]
    set vlnv [get_property VLNV $cell]
    if {[string match "xilinx.com:ip:xlconstant:*" $vlnv]} {
        if {[expr {[get_property CONFIG.CONST_VAL $cell]}] == 0} {
            return {}
        }
    } elseif {[string match "xilinx.com:ip:xlconcat:*" $vlnv]} {
        set bits {}
        set offset 0
        set nports [get_property CONFIG.NUM_PORTS $cell]
        for {set i 0} {$i < $nports} {incr i} {
            set w [get_property CONFIG.IN${i}_WIDTH $cell]
            foreach b [vexii_driven_bits [get_bd_pins $cell/In$i] $w] {
                lappend bits [expr {$offset + $b}]
            }
            incr offset $w
        }
        return $bits
    }
    set all {}
    for {set i 0} {$i < $width} {incr i} { lappend all $i }
    return $all
}

proc post_propagate {cellpath otherInfo} {
    set edge_ids {}
    foreach id [split [get_property -quiet CONFIG.PLIC_EDGE_SOURCES [get_bd_cells $cellpath]] ,] {
        if {$id ne ""} { lappend edge_ids [string trim $id] }
    }

    # sensitivity of every typed driver bit
    foreach {port want} {irq LEVEL_HIGH irq_edge EDGE_RISING} {
        set sens [get_property -quiet CONFIG.SENSITIVITY [get_bd_pins $cellpath/$port]]
        foreach s [split $sens :] {
            if {$s ne "" && $s ne "NULL" && $s ne $want} {
                bd::send_msg -of $cellpath -type ERROR -msg_id 1 -text ": $port SENSITIVITY is $sens;\
                    every source on $port must be $want (level sources on irq, rising edge sources on irq_edge)"
                return
            }
        }
    }

    # bit positions: the gateway type of each driven source must match its port
    foreach port {irq irq_edge} {
        set pin [get_bd_pins $cellpath/$port]
        set lsb [get_property RIGHT $pin]
        set width [expr {[get_property LEFT $pin] - $lsb + 1}]
        foreach b [vexii_driven_bits $pin $width] {
            set id [expr {$lsb + $b}]
            set is_edge [expr {[lsearch -exact $edge_ids $id] >= 0}]
            if {$port eq "irq" && $is_edge} {
                bd::send_msg -of $cellpath -type ERROR -msg_id 2 -text ": irq bit $id is driven, but PLIC source $id\
                    has a rising edge gateway (PLIC_EDGE_SOURCES = [join $edge_ids ,]); connect edge sources to irq_edge"
                return
            }
            if {$port eq "irq_edge" && !$is_edge} {
                bd::send_msg -of $cellpath -type ERROR -msg_id 3 -text ": irq_edge bit $id is driven, but PLIC source $id\
                    has a level gateway (PLIC_EDGE_SOURCES = [join $edge_ids ,]); connect level sources to irq"
                return
            }
        }
    }
}
