`timescale 1ns/1ps
// Production debounce thresholds, real raster ticks and the FPGA top.
module tb_inputs;
    import dash_pkg::*;
    bit sysclk;
    bit [2:0] btn;
    always #4 sysclk = !sysclk;
    wire hdmi_clk_p, hdmi_clk_n;
    wire [2:0] hdmi_d_p, hdmi_d_n;
    pynq_z2_top board (.*);

    int jumps, starts, endless_starts;
    always @(posedge board.clk) begin
        if (board.action_press) jumps++;
        if (board.restart_press) starts++;
        if (board.endless_press) endless_starts++;
    end

    task automatic pulse(input bit [2:0] pins, input int cycles);
        btn = pins;
        repeat (cycles) @(negedge board.clk);
        btn = 0;
        repeat (4) @(negedge board.clk); // drain synchronizer and edge pulse
    endtask

    task automatic update_game;
        wait (board.frame_tick === 1);
        @(posedge board.clk);
        @(negedge board.clk);
        if (board.busy !== 1) $fatal(1,"No game update at vertical blanking");
        repeat (5) begin
            if (board.active !== 0) $fatal(1,"Collision reads during scanout");
            @(negedge board.clk);
        end
        if (board.busy !== 0) $fatal(1,"Update missed its deadline");
    endtask

    initial begin
        wait (board.rst === 0);
        @(negedge board.clk);
        pulse(3'b111, 125999);
        if (jumps || starts || endless_starts || board.action !== 0)
            $fatal(1,"Subthreshold press accepted");
        pulse(3'b010, 126000);
        if (starts != 1 || jumps || endless_starts || board.state !== READY)
            $fatal(1,"BTN1 pulse or frame gating");
        update_game();
        if (board.state !== PLAY || board.endless !== 0 || board.player_x !== 160)
            $fatal(1,"BTN1 must start Classic");

        pulse(3'b001, 126000);
        repeat (126000) @(negedge board.clk);
        if (board.action !== 0 || board.game.action_pending !== 1 || jumps != 1 ||
            board.player_y !== 408)
            $fatal(1,"BTN0 must leave a pending tap after release");
        update_game();
        if (board.velocity !== -42 || board.player_y !== 397 || board.game.action_pending !== 0)
            $fatal(1,"BTN0 jump was lost");

        pulse(3'b100, 200000);
        update_game();
        if (board.state !== PLAY || board.endless !== 1 || board.player_x !== 0 ||
            starts != 1 || jumps != 1 || endless_starts != 1)
            $fatal(1,"BTN2 must start Endless exactly once");
        $display("PASS tb_inputs");
        $finish;
    end
    initial begin #55000000; $fatal(1,"Timeout waiting for three game updates"); end
endmodule
