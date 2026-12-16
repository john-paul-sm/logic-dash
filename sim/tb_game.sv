`timescale 1ns/1ps
module tb_game;
    import dash_pkg::*;
    bit clk, rst, frame_tick, action_held, action_press, restart_press;
    bit endless_press;
    always #5 clk = !clk;
    world_t player_x, trail_query_x;
    logic [8:0] player_y, trail_y;
    fixed_t velocity;
    mode_t mode;
    logic endless;
    section_t section, upcoming_section;
    state_t state;
    logic [2:0] cube_angle;
    logic [9:0] x=0, y=0;
    world_t world_x;
    logic [23:0] rgb;
    terrain_t level_tile;
    logic busy;
    bit capturing;
    dash_game dut (.query_x(capturing ? world_x : trail_query_x), .*);
    dash_renderer renderer (.*);

    task automatic expect_pixel(input int col, input int row, input logic [23:0] expected);
        @(negedge clk);
        capturing = 1;
        x = 10'(col);
        y = 10'(row);
        repeat (RENDER_STAGES) @(posedge clk);
        #1;
        capturing = 0;
        if (rgb !== expected) $fatal(1,"Pixel (%0d,%0d): expected %h, got %h",col,row,expected,rgb);
    endtask

    task automatic capture(input string name);
        int fd;
        if ($test$plusargs("frames")) begin
            fd = $fopen({name,".ppm"}, "wb");
            if (fd == 0) $fatal(1,"Cannot open frame capture");
            $fwrite(fd, "P6\n640 480\n255\n");
            capturing = 1;
            // Stream across row boundaries, skipping the fill cycles and
            // draining the last pixels before the game can advance.
            for (int i=0; i<640*480+RENDER_STAGES-1; i++) begin
                @(negedge clk);
                if (i < 640*480) begin
                    x = 10'(i%640);
                    y = 10'(i/640);
                end
                @(posedge clk); #1;
                if (i >= RENDER_STAGES-1) begin
                    if ($isunknown(rgb)) $fatal(1,"Undefined visible pixel");
                    $fwrite(fd,"%c%c%c",rgb[23:16],rgb[15:8],rgb[7:0]);
                end
            end
            $fclose(fd);
            capturing = 0;
        end
    endtask

    // Compare at architectural commit, not the earlier input sampling edge.
    int trace_fd;
    initial if ($test$plusargs("trace")) begin
        trace_fd = $fopen("game.trace","w");
        if (!trace_fd) $fatal(1,"Cannot open game.trace");
    end
    // Pending events may change while busy. The architectural snapshot may not.
    wire [71:0] snapshot = {state,endless,section,upcoming_section,player_x,
        dut.pos_q,velocity,cube_angle,dut.spin_div,dut.shuffle_state,dut.remaining_modes};
    // Track the five clocks after a request independently of the DUT phase.
    logic [4:0] in_flight;
    logic [71:0] previous;
    bit may_change;
    always @(posedge clk) begin
        if (!rst) begin
            assert (busy === (|in_flight) && !(frame_tick && busy))
                else $fatal(1,"Unexpected busy or overlapping frame requests");
            assert (may_change || snapshot === previous)
                else $fatal(1,"Game state changed outside COMMIT");
        end
        assert (dut.history_we === 0 || (!rst && in_flight[4] && dut.history_we === 1))
            else $fatal(1,"Invalid history write outside COMMIT or during reset");
        previous <= snapshot;
        may_change <= rst || in_flight[4];
        in_flight <= rst ? '0 : {in_flight[3:0],frame_tick};
    end
    task automatic finish_frame;
        if (!rst) begin
            repeat (5) begin
                if (busy !== 1) $fatal(1,"Game update ended early");
                @(negedge clk);
            end
        end
        if (busy !== 0) $fatal(1,"Game update missed deadline");
        if (trace_fd) $fdisplay(trace_fd,"%h",{snapshot,dut.action_pending,dut.restart_pending,dut.endless_pending});
    endtask
    task automatic frame;
        @(negedge clk); frame_tick = 1;
        @(negedge clk); frame_tick = 0;
        finish_frame();
    endtask
    task automatic start_run;
        // A debounced press can arrive and end between game updates.
        @(negedge clk); restart_press = 1;
        @(negedge clk); restart_press = 0;
        frame();
        if (state !== PLAY || endless || mode !== CUBE || player_x !== START_X ||
            player_y !== GROUND_Q/4) $fatal(1,"Restart failed");
    endtask
    task automatic start_endless_run;
        @(negedge clk); endless_press = 1;
        @(negedge clk); endless_press = 0;
        frame();
        if (state !== PLAY || !endless || player_x !== 0)
            $fatal(1,"Endless start failed");
    endtask
    task automatic cube_input(input int offset = 0);
        action_held = 0;
        case (int'(player_x)+offset+60)
            16*32,25*32,37*32,48*32,59*32,69*32: begin
                @(negedge clk); action_press = 1;
                @(negedge clk); action_press = 0;
            end
            default: ;
        endcase
    endtask
    task automatic check_ship_landing;
        world_t landed_x;
        terrain_t obstacle;
        repeat ((SHIP_X - START_X) / STEP_X) begin
            cube_input();
            frame();
        end
        if (state !== PLAY || mode !== SHIP) $fatal(1,"Could not reach the ship portal");

        repeat (55) frame();
        if (state !== PLAY || player_y !== GROUND_Q/4 || velocity !== 0)
            $fatal(1,"Ship did not land safely on flat ground");
        landed_x = player_x;
        repeat (5) frame();
        if (state !== PLAY || player_y !== GROUND_Q/4 || velocity !== 0 ||
            player_x !== landed_x + 13'(5*STEP_X))
            $fatal(1,"Landed ship did not keep scrolling along the floor");

        action_held = 1;
        repeat (4) frame();
        if (state !== PLAY || velocity >= 0 || player_y >= GROUND_Q/4)
            $fatal(1,"Ship could not take off again");

        action_held = 0;
        repeat (100) frame();
        obstacle = terrain(player_x + 13'(STEP_X + RADIUS));
        if (state !== CRASH || obstacle.floor_y >= FLOOR_Y)
            $fatal(1,"The first raised gate should still crash a low-flying ship");
    endtask
    function automatic int flight_target(input int px);
        terrain_t t;
        for (int d=-8; d<=160; d+=4) begin
            t = course_terrain(world_t'(px+d), endless, section, upcoming_section);
            if (t.roof > ROOF_Y) return (int'(t.floor_y)+int'(t.roof))/2;
        end
        return 240;
    endfunction

    task automatic check_endless;
        localparam int SECTION_FRAMES = SECTION_WIDTH / STEP_X;
        logic [2:0] bag, first_modes;
        logic [5:0] layouts;
        mode_t prior_mode;
        section_t preview;
        terrain_t preview_tile;
        int expected_y, target;
        // Uncompressed reference. No ring addresses or RTL backstep arithmetic.
        int wave_y [0:SECTION_WIDTH-1];
        bit climbing;

        bag = 0;
        layouts = 0;
        first_modes = 0;
        prior_mode = CUBE;
        start_endless_run();
        for (int index=0; index<24; index++) begin
            if (mode >= 3 || bag[mode] || (index > 0 && mode == prior_mode))
                $fatal(1,"Repeated mode in the endless shuffle at section %0d",index);
            bag[mode] = 1;
            layouts[{mode,1'b0} + section.shifted] = 1;
            if (index%3 == 0) first_modes[mode] = 1;
            if (index%3 == 2) begin
                if (bag != 3'b111) $fatal(1,"A shuffle group missed a mode");
                bag = 0;
            end
            prior_mode = mode;
            expected_y = (mode == CUBE ? GROUND_Q : ENTRY_Q) / 4;
            if (player_y !== 9'(expected_y) || velocity !== 0 || cube_angle !== 0)
                $fatal(1,"Unsafe endless entry pose in section %0d",index);
            if (mode == WAVE) begin
                wave_y[0] = 240;
                trail_query_x = 0;
                #1;
                if (trail_y !== player_y) $fatal(1,"Wave history did not reset at the portal");
            end

            preview = upcoming_section;
            preview_tile = course_terrain(world_t'(SECTION_WIDTH+640), endless, section, upcoming_section);
            climbing = 0;
            for (int step=0; step<SECTION_FRAMES; step++) begin
                case (mode)
                    CUBE: cube_input(START_X - (section.shifted ? 128 : 0));
                    SHIP: begin
                        target = flight_target(player_x);
                        action_held = int'(player_y) + 2*int'($signed(velocity)) >= target;
                    end
                    WAVE: begin
                        target = flight_target(player_x);
                        if (int'(player_y) > target+16) climbing = 1;
                        if (int'(player_y) < target-16) climbing = 0;
                        action_held = climbing;
                    end
                    default: $fatal(1,"Unknown endless mode");
                endcase
                frame();
                if (state !== PLAY || !endless)
                    $fatal(1,"Endless route stopped at section %0d, mode %0d, x=%0d y=%0d",
                           index,mode,player_x,player_y);
                if (player_x !== world_t'(((step+1) % SECTION_FRAMES)*STEP_X))
                    $fatal(1,"Endless position did not wrap at the portal");
                if (prior_mode == WAVE && step < SECTION_FRAMES-1) begin
                    for (int j=1; j<=STEP_X; j++)
                        wave_y[step*STEP_X+j] = wave_y[step*STEP_X] + (action_held ? -j : j);
                    if (player_y !== wave_y[player_x])
                        $fatal(1,"Endless wave position at x=%0d",player_x);
                    for (int d=0; d<=PLAYER_X && d<=player_x; d++) begin
                        trail_query_x = world_t'(player_x-d);
                        #1;
                        if (trail_y !== wave_y[trail_query_x])
                            $fatal(1,"Endless trail section=%0d x=%0d query=%0d expected=%0d got=%0d",
                                   index,player_x,trail_query_x,wave_y[trail_query_x],trail_y);
                    end
                end
            end
            if (section !== preview ||
                course_terrain(13'd640, endless, section, upcoming_section) !== preview_tile)
                $fatal(1,"Queued terrain changed as it crossed the portal");
        end
        if ($countones(first_modes) < 2 || layouts !== 6'b111111)
            $fatal(1,"Incomplete endless coverage: first modes=%b layouts=%b",first_modes,layouts);

        action_held = 0;
        repeat (150) frame();
        if (state !== CRASH || !endless) $fatal(1,"Endless hazards should still cause a crash");
        start_endless_run();
        start_run();
    endtask
    task automatic check_event_priority;
        section_t preview;
        start_run();
        // The event is sampled on the update edge itself. No held level
        // or pending event can mask a missing same-cycle bypass.
        action_press = 1;
        frame_tick = 1;
        @(negedge clk);
        action_press = 0;
        frame_tick = 0;
        finish_frame();
        if (velocity !== -42 || dut.pos_q !== 1590 || dut.action_pending !== 0)
            $fatal(1,"Same-edge jump missed or retained");

        // A second tap is remembered between updates, then expires in air.
        action_press = 1;
        @(negedge clk);
        action_press = 0;
        if (dut.action_pending !== 1 || dut.pos_q !== 1590)
            $fatal(1,"Between-frame tap changed motion or was lost");
        frame();
        if (dut.action_pending !== 0 || velocity !== -40 || dut.pos_q !== 1550)
            $fatal(1,"Airborne tap must expire on the next update");
        repeat (42) frame();
        if (state !== PLAY || dut.pos_q !== 1632 || velocity !== 0)
            $fatal(1,"Airborne tap unexpectedly retriggered on landing");

        // Start a jump 144 pixels before tile 16. On step 40 the bottom
        // is 386. Both edge floors (399,401) clear it, the apex (385) does not.
        start_run();
        repeat (52) frame();
        if (player_x !== 368) $fatal(1,"Apex setup");
        action_held = 1;
        frame();
        action_held = 0;
        repeat (38) frame();
        if (state !== PLAY || player_x !== 524 || dut.next_y !== 378)
            $fatal(1,"Unexpected trajectory before spike tip");
        frame();
        if (state !== CRASH || player_x !== 524)
            $fatal(1,"Interior spike contact must freeze x at 524");

        // Seven idle ticks select a WAVE first section from the reset seed.
        rst = 1;
        frame();
        rst = 0;
        repeat (7) frame();
        restart_press = 1;
        endless_press = 1;
        frame_tick = 1;
        @(negedge clk);
        frame_tick = 0;
        restart_press = 0;
        endless_press = 0;
        finish_frame();
        if (state !== PLAY || endless !== 1 || mode !== WAVE || player_x !== 0)
            $fatal(1,"Endless must win simultaneous start requests");
        preview = upcoming_section;
        repeat (235) begin
            action_held = 1;
            frame();
            action_held = 0;
            frame();
        end
        repeat (41) frame();
        if (state !== PLAY || player_x !== 2044 || player_y !== 404 ||
            dut.next_y !== 408 || dut.section_wrap !== 1)
            $fatal(1,"Did not exercise simultaneous floor contact and portal");
        frame();
        if (dut.hit !== 1) $fatal(1,"Expected contact on portal transaction");
        if (state !== PLAY || section !== preview || player_x !== 0 || velocity !== 0 ||
            player_y !== (preview.mode == CUBE ? 408 : 240))
            $fatal(1,"Endless portal must win over contact and restore entry pose");
    endtask
    task automatic check_scheduler;
        start_run();
        frame_tick = 1;
        @(negedge clk);
        frame_tick = 0;
        // A tap after capture belongs to the next transaction.
        action_press = 1;
        @(negedge clk);
        action_press = 0;
        repeat (4) @(negedge clk);
        if (busy !== 0 || player_x !== 164 || velocity !== 0 || dut.action_pending !== 1)
            $fatal(1,"New press leaked into the in-flight move or disappeared");
        frame();
        if (player_x !== 168 || velocity !== -42 || dut.action_pending !== 0)
            $fatal(1,"Queued press not consumed on following update");

        // Reset while reads are outstanding. No delayed write may survive.
        frame_tick = 1;
        @(negedge clk);
        frame_tick = 0;
        repeat (2) @(negedge clk);
        rst = 1;
        @(negedge clk);
        rst = 0;
        repeat (6) @(negedge clk);
        if (busy !== 0 || state !== READY || player_x !== START_X || velocity !== 0)
            $fatal(1,"Aborted move survived reset");
    endtask
    int target, frames, old_y, expected_y [0:END_X], jumps;
    bit climbing, spun, was_grounded, saw_climb, saw_dive;
    initial begin
        rst = 1;
        frame();
        rst = 0;
        if (state !== READY) $fatal(1,"Power-up screen");
        expect_pixel(166, 199, 24'hf3f4ec); // First column of L
        expect_pixel(170, 199, 24'h121c32); // Adjacent unlit glyph column
        expect_pixel(18, 20, 24'h0c1426);
        expect_pixel(94, 23, 24'h0c1426);
        expect_pixel(95, 23, 24'h30415c);
        expect_pixel(313, 23, 24'h30415c);
        expect_pixel(463, 23, 24'h30415c);
        expect_pixel(544, 23, 24'h30415c);
        expect_pixel(545, 23, 24'h0c1426);
        expect_pixel(PLAYER_X, GROUND_Q/4, 24'hffffff);
        expect_pixel(PLAYER_X+2, GROUND_Q/4-2, 24'hffffff);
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
        check_ship_landing();
        start_run();

        for (frames=0; frames<1800; frames++) begin
            case (mode)
                CUBE: cube_input();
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
        check_endless();
        check_event_priority();
        if (trace_fd) $fclose(trace_fd);
        trace_fd = 0;
        check_scheduler();
        $display("PASS tb_game");
        $finish;
    end
endmodule
