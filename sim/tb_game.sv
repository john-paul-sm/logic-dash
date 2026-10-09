`timescale 1ns/1ps
module tb_game;
    import dash_pkg::*;
    bit clk, rst, frame_tick, action_held, action_press, restart_press;
    always #5 clk = !clk;
    world_t player_x, trail_query_x;
    logic [8:0] player_y, trail_y;
    fixed_t velocity;
    mode_t mode;
    state_t state;
    logic [2:0] cube_angle;
    logic [9:0] x=0, y=0;
    world_t world_x;
    logic [23:0] rgb;
    bit capturing;
    dash_game dut (.trail_query_x(capturing ? world_x : trail_query_x), .*);
    dash_renderer renderer (.*);

    task automatic capture(input string name);
        int fd;
        if ($test$plusargs("frames")) begin
            fd = $fopen({name,".ppm"}, "wb");
            if (fd == 0) $fatal(1,"Cannot open frame capture");
            $fwrite(fd, "P6\n640 480\n255\n");
            capturing = 1;
            for (int row=0; row<480; row++) begin
                for (int col=0; col<640; col++) begin
                    @(negedge clk);
                    x=col; y=row;
                    @(posedge clk); #1;
                    if ($isunknown(rgb)) $fatal(1,"Undefined visible pixel");
                    $fwrite(fd,"%c%c%c",rgb[23:16],rgb[15:8],rgb[7:0]);
                end
            end
            $fclose(fd);
            capturing = 0;
        end
    endtask

    task automatic frame;
        @(negedge clk); frame_tick = 1;
        @(negedge clk); frame_tick = 0;
    endtask
    task automatic start_run;
        // A debounced press can arrive and end between game updates.
        @(negedge clk); restart_press = 1;
        @(negedge clk); restart_press = 0;
        frame();
        if (state !== PLAY || mode !== CUBE || player_x !== START_X ||
            player_y !== GROUND_Q/4) $fatal(1,"Restart failed");
    endtask
    function automatic int flight_target(input int px);
        terrain_t t;
        for (int d=-8; d<=160; d+=4) begin
            t = terrain(world_t'(px+d));
            if (t.roof > ROOF_Y) return (int'(t.floor_y)+int'(t.roof))/2;
        end
        return 240;
    endfunction
    int target, frames, old_y, expected_y [0:END_X], jumps;
    bit climbing, spun, was_grounded, saw_climb, saw_dive;
    initial begin
        rst = 1;
        frame();
        rst = 0;
        if (state !== READY) $fatal(1,"Power-up screen");
        capture("ready");
        start_run();
        action_held = 1;
        was_grounded = 1;
        repeat (55) begin
            frame();
            if (was_grounded && player_y < GROUND_Q/4) jumps++;
            was_grounded = player_y == GROUND_Q/4;
            if (cube_angle != 0) spun = 1;
        end
        if (jumps != 2 || !spun) $fatal(1,"Held jump/rotation");
        action_held = 0;
        start_run();
        repeat (100) frame();
        if (state !== CRASH) $fatal(1,"Missed first spike");
        capture("crash");
        old_y = player_x;
        frame();
        if (state !== CRASH || player_x != old_y) $fatal(1,"Crash must freeze");
        start_run();

        for (frames=0; frames<1800; frames++) begin
            case (mode)
                CUBE: begin
                    action_held = 0;
                    case (player_x+60)
                        16*32,25*32,37*32,48*32,59*32,69*32: begin
                            @(negedge clk); action_press = 1;
                            @(negedge clk); action_press = 0;
                        end
                        default: ;
                    endcase
                end
                SHIP: begin
                    target = flight_target(player_x);
                    action_held = int'(player_y) + 2*int'($signed(velocity)) >= target;
                    if (velocity < -10) saw_climb = 1;
                    if (velocity > 10) saw_dive = 1;
                end
                WAVE: begin
                    target = flight_target(player_x);
                    if (int'(player_y) > target+16) climbing = 1;
                    if (int'(player_y) < target-16) climbing = 0;
                    action_held = climbing;
                end
                default: $fatal(1,"Unknown mode");
            endcase
            old_y = player_y;
            frame();
            if (state == CRASH) $fatal(1,"Route crashed at x=%0d y=%0d",player_x,player_y);
            if (player_x != START_X + STEP_X*(frames+1)) $fatal(1,"Scroll");
            case (player_x)
                504: capture("cube");
                3060: capture("ship");
                5420: capture("wave");
                default: ;
            endcase
            if (player_x == SHIP_X && mode !== SHIP) $fatal(1,"Ship portal");
            if (player_x == WAVE_X && mode !== WAVE) $fatal(1,"Wave portal");
            if (mode == WAVE) begin
                expected_y[player_x] = player_y;
                if (player_x > WAVE_X) begin
                    if (int'(player_y)-old_y != (action_held ? -4 : 4)) $fatal(1,"Wave slope");
                    for (int i=1; i<4; i++)
                        expected_y[player_x-i] = int'(player_y) + (action_held ? i : -i);
                end
                for (int i=0; i<=PLAYER_X && player_x-i>=WAVE_X; i++) begin
                    trail_query_x = world_t'(player_x-i);
                    #1;
                    if (trail_y !== 9'(expected_y[player_x-i]))
                        $fatal(1,"Trail mismatch at world x=%0d",trail_query_x);
                end
            end
        end
        if (state !== COMPLETE || !saw_climb || !saw_dive) $fatal(1,"Finish/ship motion");
        capture("finish");
        repeat (3) frame();
        if (player_x != END_X || state !== COMPLETE) $fatal(1,"Finish must wait");
        start_run();
        $display("PASS tb_game");
        $finish;
    end
endmodule
