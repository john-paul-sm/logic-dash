`timescale 1ns/1ps
module tb_frame_commit;
    import dash_pkg::*;

    bit clk, rst, frame_tick, action_held, action_press, restart_press, endless_press;
    world_t query_x = '0;
    world_t player_x;
    terrain_t level_tile;
    logic busy, endless;
    state_t state;
    section_t section, upcoming_section;
    logic [8:0] player_y;
    fixed_t velocity;
    logic [2:0] cube_angle;
    dash_game dut (.mode(), .trail_y(), .*);

    always #5 clk = !clk;

    wire [71:0] published = {state, endless, section, upcoming_section, player_x,
        dut.pos_q, velocity, cube_angle, dut.spin_div, dut.shuffle_state, dut.remaining_modes};
    wire [2:0] pending = {dut.action_pending, dut.restart_pending, dut.endless_pending};
    localparam int HISTORY_DEPTH = PLAYER_X / STEP_X + 1;
    wire [10*HISTORY_DEPTH-1:0] history_words;
    for (genvar i = 0; i < HISTORY_DEPTH; i++) begin : observe_history
        assign history_words[10*i +: 10] = {dut.history[i], 2'b00};
    end

    logic [71:0] before_capture;
    string scenario;

    // Sample the write controls before the edge updates the DUT, then check
    // the entire array after the edge. Uninitialized entries must stay intact.
    task automatic clock_edge(input int offset, input int write_addr = -1,
                              input logic [9:0] write_data = '0);
        logic [10*HISTORY_DEPTH-1:0] expected_history;
        logic [5:0] expected_newest;
        @(posedge clk);
        expected_newest = rst ? 6'd0 : (write_addr >= 0 ? 6'(write_addr) : dut.newest);
        expected_history = history_words;
        if (dut.history_we !== (write_addr >= 0))
            $fatal(1,"%s N+%0d history_we expected=%b got=%b",
                   scenario, offset, write_addr >= 0, dut.history_we);
        if (write_addr >= 0) begin
            if (dut.history_addr !== 6'(write_addr) || dut.history_data !== write_data)
                $fatal(1,"%s N+%0d history write expected addr=%0d data=%h got addr=%0d data=%h",
                       scenario, offset, write_addr, write_data, dut.history_addr, dut.history_data);
            expected_history[10*write_addr +: 10] = write_data;
        end
        #1;
        if (dut.newest !== expected_newest)
            $fatal(1,"%s N+%0d newest expected=%0d got=%0d", scenario, offset,
                   expected_newest, dut.newest);
        if (history_words !== expected_history)
            for (int i = 0; i < HISTORY_DEPTH; i++)
                if (history_words[10*i +: 10] !== expected_history[10*i +: 10])
                    $fatal(1,"%s N+%0d history[%0d] expected=%h got=%h", scenario, offset, i,
                           expected_history[10*i +: 10], history_words[10*i +: 10]);
    endtask

    task automatic uncommitted_edge(input int offset);
        clock_edge(offset);
        if (busy !== 1 || published !== before_capture)
            $fatal(1,"%s N+%0d before COMMIT expected busy=1 state=%h got busy=%b state=%h",
                   scenario, offset, before_capture, busy, published);
    endtask

    // Stimulus changes on falling edges. N is the rising edge with frame_tick.
    task automatic capture_frame;
        if (busy !== 0) $fatal(1,"%s at capture expected busy=0 got=%b",scenario,busy);
        before_capture = published;
        frame_tick = 1;
        uncommitted_edge(0);
        @(negedge clk);
        frame_tick = 0;
    endtask

    task automatic advance_to_commit(input int first_offset = 1);
        for (int offset = first_offset; offset <= 4; offset++) begin
            uncommitted_edge(offset);
            @(negedge clk);
        end
    endtask

    task automatic commit_frame(input int write_addr = -1, input logic [9:0] write_data = '0);
        clock_edge(5, write_addr, write_data);
        if (busy !== 0) $fatal(1,"%s N+5 after COMMIT expected busy=0 got=%b",scenario,busy);
        @(negedge clk);
    endtask

    task automatic frame;
        capture_frame();
        advance_to_commit();
        commit_frame();
    endtask

    task automatic expect_pose(input state_t expected_state, input world_t expected_x,
                               input fixed_t expected_pos, input fixed_t expected_vel);
        if (state !== expected_state || player_x !== expected_x || dut.pos_q !== expected_pos ||
            player_y !== expected_pos[10:2] || velocity !== expected_vel)
            $fatal(1,"%s N+5 pose expected state=%0d x=%0d yq=%0d y=%0d v=%0d got state=%0d x=%0d yq=%0d y=%0d v=%0d",
                   scenario, expected_state, expected_x, expected_pos, expected_pos[10:2], expected_vel,
                   state, player_x, dut.pos_q, player_y, velocity);
    endtask

    task automatic expect_pending(input int offset, input logic [2:0] expected);
        if (pending !== expected)
            $fatal(1,"%s N+%0d pending expected=%b got=%b",scenario,offset,expected,pending);
    endtask

    task automatic reset_game;
        rst = 1;
        clock_edge(0);
        @(negedge clk);
        rst = 0;
    endtask

    task automatic start_classic;
        restart_press = 1;
        capture_frame();
        restart_press = 0;
        advance_to_commit();
        commit_frame();
        expect_pose(PLAY, 160, 1632, 0);
        if (endless !== 0 || section !== {CUBE, 1'b0})
            $fatal(1,"%s N+5 expected Classic Cube got endless=%b section=%b",scenario,endless,section);
    endtask

    task automatic check_commit_tap;
        scenario = "commit tap / Classic start";
        reset_game();
        start_classic();

        scenario = "commit tap / grounded move";
        capture_frame();
        advance_to_commit();
        expect_pending(4, 3'b000);
        action_press = 1;
        commit_frame();
        action_press = 0;
        expect_pose(PLAY, 164, 1632, 0);
        expect_pending(5, 3'b100);

        scenario = "commit tap / queued jump";
        capture_frame();
        expect_pending(0, 3'b000);
        advance_to_commit();
        commit_frame();
        expect_pose(PLAY, 168, 1590, -42);
        expect_pending(5, 3'b000);
    endtask

    task automatic expect_issue(input int offset, input world_t expected_x,
                                input logic [7:0] expected_addr);
        if (dut.level_x !== expected_x || dut.level.addr !== expected_addr)
            $fatal(1,"%s N+%0d ROM issue expected x=%0d addr=%0d got x=%0d addr=%0d",
                   scenario, offset, expected_x, expected_addr, dut.level_x, dut.level.addr);
    endtask

    task automatic expect_tile(input int offset, input terrain_t expected);
        if (level_tile !== expected)
            $fatal(1,"%s N+%0d ROM response expected roof=%0d floor=%0d spike=%b got roof=%0d floor=%0d spike=%b",
                   scenario, offset, expected.roof, expected.floor_y, expected.spike,
                   level_tile.roof, level_tile.floor_y, level_tile.spike);
    endtask

    task automatic probe_edge(input int offset, input world_t expected_x, input logic [7:0] expected_addr,
                              input terrain_t expected_tile, input bit expected_hit);
        expect_issue(offset, expected_x, expected_addr);
        uncommitted_edge(offset);
        expect_tile(offset, expected_tile);
        if (dut.hit !== expected_hit)
            $fatal(1,"%s N+%0d accumulated hit expected=%b got=%b",scenario,offset,expected_hit,dut.hit);
        @(negedge clk);
    endtask

    task automatic check_apex_and_rom;
        scenario = "apex / trajectory setup";
        reset_game();
        start_classic();
        repeat (52) frame();
        action_held = 1;
        frame();
        action_held = 0;
        repeat (38) frame();
        expect_pose(PLAY, 524, 1476, 34);

        scenario = "apex / shared ROM";
        query_x = 368;
        capture_frame();
        if (dut.candidate_pos !== 13'sd1512 || dut.candidate_vel !== 13'sd36 ||
            dut.candidate_y !== 9'd378)
            $fatal(1,"%s N+0 candidate expected yq=1512 v=36 y=378 got yq=%0d v=%0d y=%0d",
                   scenario, dut.candidate_pos, dut.candidate_vel, dut.candidate_y);
        // The candidate bottom is 386. Tile 16's edges clear it; the tip does not.
        probe_edge(1, 520, 16, {9'd64, 9'd399, 1'b1}, 0);
        probe_edge(2, 536, 16, {9'd64, 9'd401, 1'b1}, 0);
        probe_edge(3, 527, 16, {9'd64, 9'd385, 1'b1}, 0);
        // DRAIN consumes the tip while clocking a flat renderer tile.
        probe_edge(4, 368, 11, {9'd64, 9'd416, 1'b0}, 1);
        query_x = 2920;
        #1;
        expect_issue(5, 2920, 91);
        commit_frame();
        expect_tile(5, {9'd104, 9'd270, 1'b0});
        expect_pose(CRASH, 524, 1476, 34);
    endtask

    task automatic start_wave;
        reset_game();
        repeat (7) frame();
        if (dut.shuffle_state !== 16'hac55)
            $fatal(1,"%s shuffle before start expected ac55 got %h",scenario,dut.shuffle_state);
        restart_press = 1;
        endless_press = 1;
        capture_frame();
        restart_press = 0;
        endless_press = 0;
        advance_to_commit();
        commit_frame(0, {1'b0, 9'd240});
        expect_pose(PLAY, 0, 960, 0);
        if (endless !== 1 || section !== {WAVE, 1'b1} || upcoming_section !== {CUBE, 1'b0} ||
            dut.remaining_modes !== 3'b010 || dut.shuffle_state !== 16'he22a)
            $fatal(1,"%s N+5 wave start expected endless=1 sections=101/000 bag=010 shuffle=e22a got endless=%b sections=%b/%b bag=%b shuffle=%h",
                   scenario, endless, section, upcoming_section, dut.remaining_modes, dut.shuffle_state);
        expect_pending(5, 3'b000);
    endtask

    task automatic check_wave_write_and_reset;
        scenario = "wave / start";
        start_wave();

        scenario = "wave / captured climb";
        action_held = 1;
        capture_frame();
        action_held = 0;
        advance_to_commit();
        commit_frame(1, {1'b1, 9'd236});
        expect_pose(PLAY, 4, 944, -16);

        scenario = "wave / restart with known history";
        start_wave();
        if (history_words[10 +: 10] !== {1'b1, 9'd236})
            $fatal(1,"%s expected preserved climb at history[1], got %h",scenario,dut.history[1]);

        scenario = "wave / reset on dive COMMIT";
        capture_frame();
        action_press = 1;
        restart_press = 1;
        uncommitted_edge(1);
        @(negedge clk);
        action_press = 0;
        restart_press = 0;
        advance_to_commit(2);
        expect_pending(4, 3'b110);
        if (dut.history_we !== 1 || dut.history_addr !== 6'd1 ||
            dut.history_data !== {1'b0, 9'd244})
            $fatal(1,"%s before reset expected eligible dive write addr=1 y=244 got we=%b addr=%0d data=%h",
                   scenario, dut.history_we, dut.history_addr, dut.history_data);
        rst = 1;
        endless_press = 1;
        commit_frame();
        rst = 0;
        endless_press = 0;
        expect_pose(READY, 160, 1632, 0);
        expect_pending(5, 3'b000);
        if (published !== {READY, 1'b0, CUBE, 1'b0, CUBE, 1'b0, 13'd160, 13'sd1632,
                           13'sd0, 3'd0, 2'd0, 16'h1ace, 3'd0})
            $fatal(1,"%s N+5 reset did not restore architectural state, got %h",scenario,published);

        scenario = "wave / recovery";
        start_classic();
    endtask

    initial begin
        if (STEP_X != 4 || HISTORY_DEPTH > 64 || ENTRY_Q % 16 != 0)
            $fatal(1,"Wave history needs four-pixel steps, six-bit addresses and aligned entry Y");
        @(negedge clk);
        check_commit_tap();
        $display("PASS commit tap");
        check_apex_and_rom();
        $display("PASS apex collision and shared ROM");
        check_wave_write_and_reset();
        $display("PASS wave history and COMMIT reset");
        $display("PASS tb_frame_commit");
        $finish;
    end
endmodule
