# Usage: vivado -mode batch -source scripts/build.tcl [-tclargs project]
set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root build]
set name logic_dash
file mkdir $out
set sources [concat [list [file join $root rtl game dash_pkg.sv]] \
    [file join $root rtl game dash_level.sv] [file join $root rtl game dash_game.sv] \
    [glob [file join $root rtl video *.sv]] [glob [file join $root rtl core *.sv]] \
    [glob [file join $root rtl board *.sv]]]
set pins [file join $root constraints pynq_z2.xdc]
set part xc7z020clg400-1
if {$argc == 1 && [lindex $argv 0] eq "project"} {
    create_project $name [file join $out project] -part $part
    add_files $sources
    add_files -fileset constrs_1 $pins
    set_property top pynq_z2_top [current_fileset]
    add_files -fileset sim_1 [glob [file join $root sim *.sv]]
    set_property top tb_game [get_filesets sim_1]
    set_property -dict [list xsim.simulate.xsim.more_options {-testplusarg frames}] [get_filesets sim_1]
    update_compile_order -fileset sources_1
    update_compile_order -fileset sim_1
    return
}
cd $out
read_verilog -sv $sources
read_xdc $pins
synth_design -top pynq_z2_top -part $part -flatten_hierarchy rebuilt
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -report_unconstrained -file timing.rpt
report_utilization -file utilization.rpt
report_drc -file drc.rpt
foreach delay {max min} {
    set worst [get_timing_paths -delay_type $delay -max_paths 1]
    if {![llength $worst] || [get_property SLACK $worst] < 0} {
        error "Routed $delay timing failed. See $out/timing.rpt"
    }
}
write_bitstream -force ${name}.bit
