# SKY130 constraints for logic_dash_core. One pixel clock, no generated clocks.
# Uncertainty, clock transition, driving cell and derates follow OpenLane 2's
# default base.sdc. The I/O budget and load were chosen for Phase 6.

# 25.1953125 MHz, the PYNQ-Z2 MMCM pixel clock (640x480 at about 60 Hz).
set period 39.690
create_clock -name clk -period $period [get_ports clk]
set_clock_uncertainty 0.25 [get_clocks clk]
set_clock_transition 0.15 [get_clocks clk]

# Generic board budget: 20% of the period on each side of the core.
set io_delay [expr {0.2 * $period}]

# Reset is synchronous to clk. The integrator releases it on a clock edge.
set_input_delay $io_delay -clock clk [get_ports rst]

# Buttons are asynchronous and enter two-flop synchronizers in button_filter.
set_input_delay 0 -clock clk [get_ports {btn[*]}]
set_false_path -from [get_ports {btn[*]}]

# TMDS symbols leave tmds_encoder registers and feed an off-core serializer.
set_output_delay $io_delay -clock clk [get_ports {tmds[*]}]

# Hold bounds (Phase 7). No board-level hold budget exists yet, so assume the
# external launch may change rst right after the clock edge and the external
# capture needs no hold time. The clock tree adds insertion delay inside the
# core, so rst hold must be repaired here. Replace with measured values at
# integration. The max delays above still set the setup budget.
set_input_delay -min 0 -clock clk [get_ports rst]
set_output_delay -min 0 -clock clk [get_ports {tmds[*]}]

set_driving_cell -lib_cell sky130_fd_sc_hd__inv_2 -pin Y [get_ports {rst btn[*]}]
set_load 0.05 [all_outputs]

# Design rules from OpenLane's base.sdc (MAX_FANOUT_CONSTRAINT and
# MAX_TRANSITION_CONSTRAINT defaults for sky130_fd_sc_hd). Without them the
# resizer leaves wide nets such as the 42-load history write data unbuffered.
set_max_fanout 10 [current_design]
set_max_transition 0.75 [current_design]

set_timing_derate -early 0.95
set_timing_derate -late 1.05
