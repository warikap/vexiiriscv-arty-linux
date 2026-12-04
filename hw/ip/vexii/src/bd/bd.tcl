###################################################################
#
# Block design hooks of vexii_axi (packaged as the IP's
# xilinx_blockdiagram file set, see package_ip.tcl).
#
# The irq SENSITIVITY (default LEVEL_HIGH) is propagated from the
# driver, like the interrupt inputs of the Xilinx cores: an xlconcat
# reports one value per bit, e.g. NULL:LEVEL_HIGH, where NULL marks a
# bit without an interrupt source (constant 0). The PLIC of
# VexiiRiscv has level gateways only (PlicGatewayActiveHigh): a pulse
# arriving between claim and complete is lost, so every driven bit
# must be LEVEL_HIGH; anything else is an error.
#
###################################################################

proc post_propagate {cellpath otherInfo} {
    set sens [get_property -quiet CONFIG.SENSITIVITY [get_bd_pins $cellpath/irq]]
    foreach s [split $sens :] {
        if {$s ne "" && $s ne "NULL" && $s ne "LEVEL_HIGH"} {
            bd::send_msg -of $cellpath -type ERROR -msg_id 1 -text ": irq SENSITIVITY is $sens;\
                the VexiiRiscv PLIC has level gateways only, every interrupt source must be LEVEL_HIGH"
            return
        }
    }
}
