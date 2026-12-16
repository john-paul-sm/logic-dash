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
        if (board.core.action_press) jumps++;
        if (board.core.restart_press) starts++;
        if (board.core.endless_press) endless_starts++;
    end

    task automatic pulse(input bit [2:0] pins, input int cycles);
        btn = pins;
        repeat (cycles) @(negedge board.clk);
        btn = 0;
        repeat (4) @(negedge board.clk); // drain synchronizer and edge pulse
    endtask

    task automatic update_game;
        wait (board.core.frame_tick === 1);
        @(posedge board.clk);
        @(negedge board.clk);
        if (board.core.busy !== 1) $fatal(1,"No game update at vertical blanking");
        repeat (5) begin
            if (board.core.active !== 0) $fatal(1,"Collision reads during scanout");
            @(negedge board.clk);
        end
        if (board.core.busy !== 0) $fatal(1,"Update missed its deadline");
    endtask

    // After the jump, world X = screen X + 4. The last blanking slot
    // reads spike tile 25, but the first visible slot must read flat tile 0.
    task automatic check_rollover;
        wait (board.core.x == 799 && board.core.y == 524);
        @(negedge board.clk);
        if (board.core.game.level.addr !== 25) $fatal(1,"Expected spike before rollover");
        @(negedge board.clk);
        if (board.core.x !== 0 || board.core.y !== 0 || board.core.active !== 1 ||
            board.core.level_tile.spike !== 1 || board.core.game.level_x !== 4 || board.core.game.level.addr !== 0)
            $fatal(1,"Wrong first visible ROM request");
        @(negedge board.clk);
        if (board.core.level_tile !== FLAT_TERRAIN || board.core.de_q !== 0)
            $fatal(1,"Wrong first ROM reply or early video enable");
        @(negedge board.clk);
        if (board.core.display.tile2 !== FLAT_TERRAIN || board.core.de_q !== 0)
            $fatal(1,"Stale terrain in stage 2 or early video enable");
        @(negedge board.clk);
        if (board.core.de_q !== 1 || board.core.rgb !== 24'h0c1426)
            $fatal(1,"First HUD pixel misaligned");

        // Row zero hides terrain. Check the transition onto the spike tip.
        wait (board.core.x == 523 && board.core.y == 385);
        @(negedge board.clk);
        if (board.core.game.level_x !== 527) $fatal(1,"Wrong spike query");
        @(negedge board.clk);
        if (board.core.level_tile !== {9'd64,9'd385,1'b1}) $fatal(1,"Wrong spike reply");
        @(negedge board.clk);
        if (board.core.display.tile2 !== {9'd64,9'd385,1'b1} || board.core.rgb !== 24'h10182e)
            $fatal(1,"Wrong stage 2 tile or pixel before spike");
        @(negedge board.clk);
        if (board.core.de_q !== 1 || board.core.rgb !== 24'hffedce)
            $fatal(1,"Expected spike tip at (523,385)");
        $display("PASS ROM rollover and spike pixel");
    endtask

    initial begin
        wait (board.rst === 0);
        @(negedge board.clk);
        pulse(3'b111, 125999);
        if (jumps || starts || endless_starts || board.core.action !== 0)
            $fatal(1,"Subthreshold press accepted");
        pulse(3'b010, 126000);
        if (starts != 1 || jumps || endless_starts || board.core.state !== READY)
            $fatal(1,"BTN1 pulse or frame gating");
        update_game();
        if (board.core.state !== PLAY || board.core.endless !== 0 || board.core.player_x !== 160)
            $fatal(1,"BTN1 must start Classic");

        pulse(3'b001, 126000);
        repeat (126000) @(negedge board.clk);
        if (board.core.action !== 0 || board.core.game.action_pending !== 1 || jumps != 1 ||
            board.core.player_y !== 408)
            $fatal(1,"BTN0 must leave a pending tap after release");
        update_game();
        if (board.core.velocity !== -42 || board.core.player_y !== 397 || board.core.game.action_pending !== 0)
            $fatal(1,"BTN0 jump was lost");

        fork
            pulse(3'b100, 200000);
            check_rollover();
        join
        update_game();
        if (board.core.state !== PLAY || board.core.endless !== 1 || board.core.player_x !== 0 ||
            starts != 1 || jumps != 1 || endless_starts != 1)
            $fatal(1,"BTN2 must start Endless exactly once");
        $display("PASS tb_inputs");
        $finish;
    end
    initial begin #55000000; $fatal(1,"Timeout waiting for three game updates"); end
endmodule
