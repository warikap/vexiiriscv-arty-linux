###################################################################
#
# Out-of-context synthesis and implementation of liteeth_axi on the
# Arty A7-35 part, for resource and timing estimates (make ooc).
#
# Usage: vivado -mode batch -source ooc.tcl  (run from build/ooc/)
# Inputs: src/liteeth_axi.v, rtl/liteeth_core.v (or the netlist given in
#         the environment variable LITEETH_NETLIST), ooc.xdc,
#         src/liteeth_axi.xdc
# Output: reports in the current directory (utilization*.rpt,
#         timing_summary.rpt, check_timing.rpt, cdc*.rpt, methodology.rpt,
#         summary.txt)
#
###################################################################

set script_dir [file normalize [file dirname [info script]]]
set part       xc7a35ticsg324-1L

set netlist [file join $script_dir rtl liteeth_core.v]
if {[info exists ::env(LITEETH_NETLIST)] && $::env(LITEETH_NETLIST) ne ""} {
    set netlist [file normalize $::env(LITEETH_NETLIST)]
}
puts "INFO: netlist $netlist"

read_verilog [list [file join $script_dir src liteeth_axi.v] $netlist]
read_xdc [file join $script_dir ooc.xdc]
read_xdc [file join $script_dir src liteeth_axi.xdc]

synth_design -top liteeth_axi -part $part -mode out_of_context
report_utilization -file utilization_synth.rpt
opt_design
place_design
phys_opt_design
route_design

report_utilization -file utilization.rpt
report_utilization -hierarchical -file utilization_hier.rpt
report_timing_summary -max_paths 10 -report_unconstrained -file timing_summary.rpt
report_timing -delay_type min_max -max_paths 5 -sort_by group -file timing_paths.rpt
check_timing -verbose -file check_timing.rpt
report_clock_interaction -file clock_interaction.rpt
report_cdc -file cdc.rpt
report_cdc -details -file cdc_details.rpt
report_exceptions -file exceptions.rpt
report_methodology -file methodology.rpt
report_drc -file drc.rpt

# Summary
set util [report_utilization -return_string]
proc util_row {util name} {
    if {[regexp -line "^\\|\\s*${name}\\s*\\|\\s*(\[0-9.\]+)" $util -> v]} { return $v }
    return "?"
}
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
set fh [open summary.txt w]
puts $fh "netlist:     $netlist"
puts $fh "slice_luts:  [util_row $util {Slice LUTs\*?}]"
puts $fh "lut_logic:   [util_row $util {LUT as Logic}]"
puts $fh "lut_memory:  [util_row $util {LUT as Memory}]"
puts $fh "slice_regs:  [util_row $util {Slice Registers}]"
puts $fh "bram_tile:   [util_row $util {Block RAM Tile}]"
puts $fh "ramb36:      [util_row $util {RAMB36/FIFO\*?}]"
puts $fh "ramb18:      [util_row $util {RAMB18}]"
puts $fh "bufg:        [util_row $util {BUFGCTRL}]"
puts $fh "wns:         $wns"
puts $fh "whs:         $whs"
close $fh
puts [exec cat summary.txt]
