# Standalone XSim tests. Start this script with Vivado in batch mode.
set root [file normalize [file join [file dirname [info script]] ..]]
set frames [expr {[lsearch -exact $argv frames] >= 0}]
set tops {tb_level tb_game tb_frame_commit tb_video tb_board tb_inputs}
set selected {}
foreach arg $argv {
    if {$arg in {frames trace}} continue
    if {$arg ni $tops} {error "Unknown test option: $arg"}
    lappend selected $arg
}
if {[llength $selected]} {set tops $selected}
set dir [file join $root build sim]
file mkdir $dir
cd $dir
proc run_tool {tool args} {
    set exe [auto_execok $tool]
    if {![llength $exe]} {error "Cannot find $tool on PATH"}
    # Vivado tools may print informational messages to stderr.
    puts [exec {*}$exe {*}$args 2>@1]
}
set files [concat [list [file join $root rtl game dash_pkg.sv] [file join $root rtl game dash_level.sv] \
                        [file join $root rtl game dash_game.sv]] \
                  [glob [file join $root rtl video *.sv]] \
                  [glob [file join $root rtl core *.sv]] \
                  [glob [file join $root rtl board *.sv]] \
                  [glob [file join $root sim *.sv]]]
run_tool xvlog -sv {*}$files
run_tool xvlog [file join $::env(XILINX_VIVADO) data verilog src glbl.v]
foreach top $tops {
    set libs {}
    if {$top in {tb_board tb_inputs}} {set libs [list -top glbl -L unisims_ver -L secureip]}
    run_tool xelab -top $top {*}$libs -snapshot $top -timescale 1ns/1ps
    set extra {}
    if {$frames && $top eq "tb_game"} {set extra [list -testplusarg frames]}
    if {"trace" in $argv && $top eq "tb_game"} {lappend extra -testplusarg trace}
    run_tool xsim $top -runall {*}$extra -log ${top}.log
    set f [open ${top}.log r]
    set result [read $f]
    close $f
    if {[string first "PASS $top" $result] < 0} {error "$top failed"}
}
