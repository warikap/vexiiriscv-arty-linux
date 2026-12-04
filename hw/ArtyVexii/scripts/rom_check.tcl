# Boot ROM check of a placed/routed checkpoint: the BRAM contents of the memory
# cells matching <cell pattern> must equal the .coe image word for word.
#
# Usage: vivado -mode batch -source rom_check.tcl \
#          -tclargs <dcp> <coe> <cell pattern> <words> <width> <ok file>
#
# - The layout is taken from the cell properties of the inferred memory
#   (RAM_ADDR_BEGIN/END, RAM_SLICE_BEGIN/END, MEM.PORTA.DATA_BIT_LAYOUT pN_dM),
#   so any mapping chosen by synthesis is decoded; parity bits (pN > 0) are
#   not supported and fail the check.
# - Every bit of the <words> x <width> image has to be covered exactly once.
# - <ok file> is deleted first and written only when the contents match;
#   the script exits with 1 on any mismatch or decoding problem.
lassign $argv dcp coe pat words width okfile
file delete -force $okfile

proc fail {msg} { puts "ERROR: rom_check: $msg"; exit 1 }

# .coe (radix 16) -> list of integers
proc read_coe {path} {
    set fh [open $path r]; set text [read $fh]; close $fh
    set body {}
    foreach ln [split $text "\n"] {
        if {[string index [string trimleft $ln] 0] ne ";"} { append body $ln "\n" }
    }
    if {![regexp -nocase {memory_initialization_radix\s*=\s*16\s*;} $body]} {
        fail "$path: memory_initialization_radix=16 expected"
    }
    if {![regexp -nocase {memory_initialization_vector\s*=([^;]*);} $body -> vec]} {
        fail "$path: memory_initialization_vector missing"
    }
    set vals {}
    foreach t [regexp -all -inline {[^\s,]+} $vec] {
        if {![string is xdigit -strict $t]} { fail "$path: bad word '$t'" }
        lappend vals [expr "0x$t"]
    }
    return $vals
}

# INIT_00..INIT_nn of a block RAM cell as a bit string, index i = memory bit i
proc init_bits {cell ninit} {
    set map {0 0000 1 0001 2 0010 3 0011 4 0100 5 0101 6 0110 7 0111
             8 1000 9 1001 a 1010 b 1011 c 1100 d 1101 e 1110 f 1111}
    set hex {}
    for {set i [expr {$ninit - 1}]} {$i >= 0} {incr i -1} {
        set v [string tolower [get_property [format INIT_%02X $i] $cell]]
        if {![regexp {^256'h([0-9a-f]{64})$} $v -> h]} { fail "$cell: unexpected INIT value '$v'" }
        append hex $h
    }
    return [string reverse [string map $map $hex]]
}

set coe_words [read_coe $coe]
if {[llength $coe_words] != $words} { fail "$coe: [llength $coe_words] words, $words expected" }

open_checkpoint $dcp
set cells [lsort -dictionary [get_cells -hier -filter "REF_NAME =~ RAMB* && NAME =~ $pat"]]
if {[llength $cells] == 0} { fail "no block RAM cell matches '$pat' in $dcp" }

# image[a] = word built from the cells, cover[a] = bit mask of the bits written
for {set a 0} {$a < $words} {incr a} { set image($a) 0; set cover($a) 0 }
foreach c $cells {
    set ref [get_property REF_NAME $c]
    switch -glob -- $ref {
        RAMB36* { set ninit 128 }
        RAMB18* { set ninit 64 }
        default { fail "$c: unsupported primitive $ref" }
    }
    set layout [get_property MEM.PORTA.DATA_BIT_LAYOUT $c]
    if {![regexp {^p(\d+)_d(\d+)$} $layout -> np nd]} { fail "$c: unknown data bit layout '$layout'" }
    if {$np != 0} { fail "$c: parity bits in use ($layout), not supported" }
    set a0 [get_property RAM_ADDR_BEGIN $c]
    set a1 [get_property RAM_ADDR_END $c]
    set s0 [get_property RAM_SLICE_BEGIN $c]
    set s1 [get_property RAM_SLICE_END $c]
    foreach v [list $a0 $a1 $s0 $s1] {
        if {![string is integer -strict $v]} { fail "$c: memory mapping properties missing" }
    }
    if {$s1 - $s0 + 1 != $nd} { fail "$c: slice $s0..$s1 does not match layout $layout" }
    if {$a0 < 0 || $a1 >= $words || $s0 < 0 || $s1 >= $width} { fail "$c: address/slice out of range" }
    if {($a1 - $a0 + 1) * $nd > $ninit * 256} { fail "$c: $layout x [expr {$a1 - $a0 + 1}] does not fit $ref" }
    set bits [init_bits $c $ninit]
    set mask [expr {((1 << $nd) - 1) << $s0}]
    for {set a $a0} {$a <= $a1} {incr a} {
        set o [expr {($a - $a0) * $nd}]
        set v [expr "0b[string reverse [string range $bits $o [expr {$o + $nd - 1}]]]"]
        if {$cover($a) & $mask} { fail "$c: address $a bits $s0..$s1 covered twice" }
        set cover($a) [expr {$cover($a) | $mask}]
        set image($a) [expr {$image($a) | ($v << $s0)}]
    }
    puts "rom_check: $c $ref $layout addr $a0..$a1 bits $s0..$s1"
}

set full [expr {(1 << $width) - 1}]
set ndiff 0
set first {}
for {set a 0} {$a < $words} {incr a} {
    if {$cover($a) != $full} { fail "address $a: bits [format 0x%x [expr {$full & ~$cover($a)}]] not covered by any cell" }
    if {$image($a) != [lindex $coe_words $a]} {
        incr ndiff
        if {[llength $first] < 4} {
            lappend first [format "0x%04x: bram 0x%08x coe 0x%08x" [expr {$a * ($width / 8)}] $image($a) [lindex $coe_words $a]]
        }
    }
}
if {$ndiff} {
    puts "ERROR: rom_check: $ndiff of $words words differ from $coe (byte addresses):"
    foreach f $first { puts "ERROR: rom_check:   $f" }
    exit 1
}
set fh [open $okfile w]
puts $fh "[llength $cells] cells, $words words equal to $coe"
close $fh
puts "rom_check: OK, $words words of [llength $cells] cells equal to $coe"
exit 0
