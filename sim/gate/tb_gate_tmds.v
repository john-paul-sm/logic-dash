`timescale 1ns / 1ps
`ifdef __ICARUS__
`define TB_EXIT(code) $finish_and_return(code)
`else
`define TB_EXIT(code) $finish
`endif
// Zero-delay, four-state lockstep comparison of the routed SKY130 netlist of
// logic_dash_core (module logic_dash_core, SKY130 functional cell models)
// against the RTL with its top renamed to logic_dash_core_rtl: the sv2v output
// OpenLane synthesized (scripts/gate_sim.sh, Icarus) or the original
// SystemVerilog (scripts/gate_sim_xsim.ps1, Vivado XSim). Both copies see the
// same clock, reset and button levels. Flops start at X in both models.
//
// Valid window, derived from the RTL: tmds_encoder assigns symbol in every
// branch, including the reset branch, so all 30 outputs are defined after the
// first rising edge with rst high. The window therefore starts at cycle 1 and
// every later cycle must show identical, fully known values (no X or Z) on
// both models. Outputs are registered, so they are sampled at the falling
// edge, half a period after the rising edge that updated them; the inputs are
// changed only after that sample.
//
// Plusargs: +CYCLES=n (default: through the end of line 2), +RESET_CYCLES=n,
// +PRESS_BTN=b +PRESS_AT=c +PRESS_LEN=n (drive after cycle c for n clocks),
// +PRESS2_BTN=b +PRESS2_AT=c +PRESS2_LEN=n (optional later press),
// +INJECT=cycle +INJECT_BIT=b (flip one observed gate bit), +INJECT_X (make it
// X instead), +VCD=file.
module tb_gate_tmds;
    localparam real PERIOD = 39.69;
    localparam [9:0] C00 = 10'b1101010100, C01 = 10'b0010101011,
                     C10 = 10'b0101010100, C11 = 10'b1010101011;

    reg clk = 1'b0;
    reg rst = 1'b1;
    reg [2:0] btn = 3'b000;
    wire [29:0] tmds_gl, tmds_rtl;

    logic_dash_core     gl  (.clk(clk), .rst(rst), .btn(btn), .tmds(tmds_gl));
    logic_dash_core_rtl rtl (.clk(clk), .rst(rst), .btn(btn), .tmds(tmds_rtl));
`ifdef GATE_SDF
    initial $sdf_annotate("core.sdf", gl);
    realtime last_edge;
    integer delayed_events = 0;
    integer delayed_cycles [0:2];
    // Count a settled, known symbol change at most once per lane per clock.
    for (genvar lane = 0; lane < 3; lane = lane + 1) begin : delay_check
        wire [9:0] symbol = tmds_gl[10*lane +: 10];
        reg [9:0] previous;
        realtime last_change;
        initial delayed_cycles[lane] = 0;
        always @(posedge clk) previous = symbol;
        always @(symbol) last_change = $realtime;
        always @(negedge clk)
            if (!rst && last_change > last_edge && symbol != previous &&
                ^symbol !== 1'bx && ^previous !== 1'bx)
                delayed_cycles[lane] = delayed_cycles[lane] + 1;
    end
    always @(posedge clk) last_edge = $realtime;
    always @(tmds_gl)
        if (!rst && $realtime > last_edge) delayed_events = delayed_events + 1;
`endif

    always #(PERIOD / 2) clk = ~clk;

    integer cycles, reset_cycles, cycle = 0;
    integer inj_cycle = -1, inj_bit = 0, inj_x = 0, injected = 0;
    integer seen = 0, seen2 = 0;
    integer press_btn = -1, press_at = 0, press_len = 0;
    integer press2_btn = -1, press2_at = 0, press2_len = 0;
    integer mismatches = 0, unknown_rtl = 0, compared = 0, first_bad = -1;
    integer data_syms = 0, ctrl_syms [0:3];
    integer lines_seen = 0, active_lines = 0, line_data = 0;
    reg [1023:0] vcd;
    reg [29:0] obs, prev, rose, fell;
    integer changes = 0;
    reg [9:0] blue;
    integer i;

    // Count rising edges. Cycle n is sampled after the n-th rising edge.
    always @(posedge clk) cycle <= cycle + 1;

    // Two synchronizer stages and the consumer's sampling edge follow
    // the requested number of stable samples.
    wire [2:0] pulses = {rtl.endless_press, rtl.restart_press, rtl.action_press};
    wire [31:0] press_delay = rtl.DEBOUNCE_CYCLES + 3;
    function integer valid_press(input integer b, at_cycle, len);
        valid_press = b >= 0 && b <= 2 && at_cycle >= reset_cycles &&
                      len >= rtl.DEBOUNCE_CYCLES && at_cycle + len <= cycles &&
                      at_cycle + rtl.DEBOUNCE_CYCLES + 3 <= cycles;
    endfunction

    initial begin
        if (!$value$plusargs("RESET_CYCLES=%d", reset_cycles)) reset_cycles = 8;
        if (!$value$plusargs("CYCLES=%d", cycles)) cycles = reset_cycles + 3 * 800;
        if ($value$plusargs("INJECT=%d", inj_cycle)) begin
            if (!$value$plusargs("INJECT_BIT=%d", inj_bit)) inj_bit = 0;
            inj_x = $test$plusargs("INJECT_X");
        end
        if ($value$plusargs("PRESS_BTN=%d", press_btn)) begin
            if (!$value$plusargs("PRESS_AT=%d", press_at)) press_at = reset_cycles + 1;
            if (!$value$plusargs("PRESS_LEN=%d", press_len)) press_len = 130000;
            $display("tb_gate_tmds: holding btn[%0d] high for cycles %0d..%0d", press_btn, press_at + 1, press_at + press_len);
        end
        if ($value$plusargs("PRESS2_BTN=%d", press2_btn)) begin
            if (!$value$plusargs("PRESS2_AT=%d", press2_at)) press2_at = 0;
            if (!$value$plusargs("PRESS2_LEN=%d", press2_len)) press2_len = 130000;
            $display("tb_gate_tmds: holding btn[%0d] high for cycles %0d..%0d", press2_btn, press2_at + 1, press2_at + press2_len);
        end
        if ($test$plusargs("INJECT") && (inj_cycle < 1 || inj_cycle > cycles || inj_bit < 0 || inj_bit >= 30)) begin
            $display("GATE-LEVEL FAIL: invalid or incomplete injection");
            `TB_EXIT(1);
        end
        if (($test$plusargs("PRESS") && !valid_press(press_btn, press_at, press_len)) ||
            ($test$plusargs("PRESS2") && (!valid_press(press2_btn, press2_at, press2_len) ||
              press2_at < press_at + press_len ||
              (press2_btn == press_btn && press2_at - press_at - press_len < rtl.DEBOUNCE_CYCLES)))) begin
            $display("GATE-LEVEL FAIL: invalid, incomplete, overlapping or unobservable press");
            `TB_EXIT(1);
        end
        if ($value$plusargs("VCD=%s", vcd)) begin
            $dumpfile(vcd);
            $dumpvars(1, tb_gate_tmds);
        end
        if (cycles < 1 || reset_cycles < 1) begin
            $display("GATE-LEVEL FAIL: CYCLES (%0d) and RESET_CYCLES (%0d) must be at least 1", cycles, reset_cycles);
            `TB_EXIT(1);
        end
        for (i = 0; i < 4; i = i + 1) ctrl_syms[i] = 0;
        $display("tb_gate_tmds: %0d reset cycles, %0d cycles, period %.2f ns", reset_cycles, cycles, PERIOD);
        if (inj_cycle >= 0)
            $display("tb_gate_tmds: injecting %s on observed gate bit %0d at cycle %0d",
                     inj_x ? "X" : "a flip", inj_bit, inj_cycle);
    end

    always @(negedge clk) begin
        // 1. Sample. Before cycle 1 no rising edge has loaded the outputs.
        if (cycle >= 1) begin
            obs = tmds_gl;
            if (cycle == inj_cycle) begin
                obs[inj_bit] = inj_x ? 1'bx : ~obs[inj_bit];
                injected = 1;
            end
            compared = compared + 1;
            if (^tmds_rtl === 1'bx) begin
                unknown_rtl = unknown_rtl + 1;
                if (unknown_rtl <= 5)
                    $display("RTL UNKNOWN cycle %0d: rtl %b", cycle, tmds_rtl);
            end
            if (obs !== tmds_rtl || ^obs === 1'bx) begin
                mismatches = mismatches + 1;
                if (first_bad < 0) first_bad = cycle;
                if (mismatches <= 10)
                    $display("MISMATCH cycle %0d (rtl x=%0d y=%0d rst=%b): gate %b rtl %b diff %b",
                             cycle, rtl.timing.x, rtl.timing.y, rst, obs, tmds_rtl, obs ^ tmds_rtl);
            end
            if (cycle > 1 && tmds_rtl !== prev) changes = changes + 1;
            if (cycle > 1) begin
                rose = rose | (~prev & tmds_rtl);
                fell = fell | (prev & ~tmds_rtl);
            end else begin
                rose = 30'd0;
                fell = 30'd0;
            end
            prev = tmds_rtl;
            blue = tmds_rtl[9:0];
            case (blue)
                C00: ctrl_syms[0] = ctrl_syms[0] + 1;
                C01: ctrl_syms[1] = ctrl_syms[1] + 1;
                C10: ctrl_syms[2] = ctrl_syms[2] + 1;
                C11: ctrl_syms[3] = ctrl_syms[3] + 1;
                default: begin data_syms = data_syms + 1; line_data = line_data + 1; end
            endcase
        end
        // 2. Line bookkeeping from the RTL raster position (after reset).
        if (!rst && rtl.timing.x == 0 && cycle > reset_cycles + 1) begin
            lines_seen = lines_seen + 1;
            if (line_data > 0) active_lines = active_lines + 1;
            line_data = 0;
        end
        // 3. Drive the next inputs.
        rst <= (cycle < reset_cycles);
        btn <= 3'b000;
        if (press_btn >= 0 && cycle >= press_at && cycle < press_at + press_len) btn[press_btn] <= 1'b1;
        if (press2_btn >= 0 && cycle >= press2_at && cycle < press2_at + press2_len) btn[press2_btn] <= 1'b1;
        if (cycle >= cycles) finish;
        if (cycle % 100000 == 0 && cycle > 0)
            $display("  ... cycle %0d, rtl x=%0d y=%0d, %0d mismatches", cycle, rtl.timing.x, rtl.timing.y, mismatches);
    end

    // RTL-side context for the log: debounced presses and game state changes.
    always @(posedge clk) begin
        // cycle is updated by a nonblocking assignment on this same edge, so
        // the edge being processed is cycle + 1.
        if (rtl.action_press || rtl.restart_press || rtl.endless_press)
            $display("  rtl press pulse at cycle %0d: jump %b classic %b endless %b",
                     cycle + 1, rtl.action_press, rtl.restart_press, rtl.endless_press);
        if (press_btn >= 0 && cycle + 1 == press_at + press_delay && pulses[press_btn] === 1'b1) seen = 1;
        if (press2_btn >= 0 && cycle + 1 == press2_at + press_delay && pulses[press2_btn] === 1'b1) seen2 = 1;
    end
    always @(rtl.state) if (cycle > 0)
        $display("  rtl game state -> %0d (0 READY, 1 PLAY, 2 CRASH, 3 COMPLETE) at cycle %0d, player_x %0d player_y %0d",
                 rtl.state, cycle, rtl.player_x, rtl.player_y);

    task finish;
        begin
`ifdef GATE_SDF
            $display("tb_gate_tmds: delayed gate events %0d", delayed_events);
            $display("tb_gate_tmds: delayed cycles B/G/R %0d %0d %0d",
                     delayed_cycles[0], delayed_cycles[1], delayed_cycles[2]);
            if (delayed_cycles[0] < 3 || delayed_cycles[1] < 3 || delayed_cycles[2] < 3) begin
                $display("GATE-LEVEL FAIL: no delayed TMDS activity across three cycles on every lane");
                `TB_EXIT(1);
            end
`endif
            $display("tb_gate_tmds: compared %0d cycles (1..%0d) x 30 bits; last rtl x=%0d y=%0d",
                     compared, cycle, rtl.timing.x, rtl.timing.y);
            $display("tb_gate_tmds: blue symbols ctrl00 %0d ctrl01 %0d ctrl10 %0d ctrl11 %0d data %0d; %0d line starts, %0d with data",
                     ctrl_syms[0], ctrl_syms[1], ctrl_syms[2], ctrl_syms[3], data_syms, lines_seen, active_lines);
            $display("tb_gate_tmds: output word changed on %0d cycles; bits that rose and fell: %0d of 30 (rose %b fell %b)",
                     changes, $countones(rose & fell), rose, fell);
            // A pass must be non-vacuous: every requested cycle compared, a
            // data symbol and an hsync symbol seen, each requested injection
            // applied and each requested press debounced by the RTL.
            if (compared != cycles || cycles < 1 || data_syms == 0 || ctrl_syms[2] == 0) begin
                $display("GATE-LEVEL FAIL: vacuous run (compared %0d of %0d cycles, %0d data, %0d hsync symbols)",
                         compared, cycles, data_syms, ctrl_syms[2]);
                `TB_EXIT(1);
            end
            if (inj_cycle >= 0 && !injected) begin
                $display("GATE-LEVEL FAIL: injection at cycle %0d was requested but never applied", inj_cycle);
                `TB_EXIT(1);
            end
            if ((press_btn >= 0 && !seen) || (press2_btn >= 0 && !seen2)) begin
                $display("GATE-LEVEL FAIL: a requested button press never produced an RTL press pulse");
                `TB_EXIT(1);
            end
            if (mismatches == 0 && unknown_rtl == 0) begin
                $display("GATE-LEVEL PASS: 0 mismatches, 0 unknowns");
                `TB_EXIT(0);
            end
            $display("GATE-LEVEL FAIL: %0d mismatching cycles (first %0d), %0d RTL-unknown cycles",
                     mismatches, first_bad, unknown_rtl);
            `TB_EXIT(1);
        end
    endtask
endmodule
