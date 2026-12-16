module dash_game (
    input  logic clk,
    input  logic rst,
    input  logic frame_tick,
    input  logic action_held,
    input  logic action_press,
    input  logic restart_press,
    input  logic endless_press,
    input  dash_pkg::world_t query_x,
    output dash_pkg::terrain_t level_tile,
    output logic busy,
    output logic [8:0] trail_y,
    output dash_pkg::state_t state,
    output dash_pkg::mode_t mode,
    output logic endless,
    output dash_pkg::section_t section,
    output dash_pkg::section_t upcoming_section,
    output dash_pkg::world_t player_x,
    output logic [8:0] player_y,
    output dash_pkg::fixed_t velocity,
    output logic [2:0] cube_angle
);
    import dash_pkg::*;

    fixed_t pos_q, next_pos, next_vel, candidate_pos, candidate_vel;
    world_t next_x;
    logic action_pending, restart_pending, endless_pending, hit;
    logic start_endless, start_run, held_q, section_wrap;
    typedef enum logic [2:0] {IDLE, LEFT, RIGHT, APEX, DRAIN, COMMIT} phase_t;
    phase_t phase;
    logic accept;
    assign busy = phase != IDLE;
    assign accept = frame_tick && !busy;
    logic [1:0] spin_div;
    logic [8:0] next_y;

    assign mode = section.mode;
    assign player_y = pos_q[10:2];
    assign next_y = next_pos[10:2];
    assign next_x = player_x + 13'(STEP_X);
    assign section_wrap = endless && next_x == SECTION_WIDTH;

    function automatic logic [2:0] mode_mask(input mode_t m);
        return 3'b001 << m;
    endfunction

    function automatic mode_t shuffle_pick(input logic [2:0] choices, input logic [2:0] roll);
        case (choices)
            3'b001: return CUBE;
            3'b010: return SHIP;
            3'b100: return WAVE;
            3'b011: return roll[0] ? SHIP : CUBE;
            3'b101: return roll[0] ? WAVE : CUBE;
            3'b110: return roll[0] ? WAVE : SHIP;
            default: begin
                case (roll)
                    0,3,6: return CUBE;
                    1,4,7: return SHIP;
                    default: return WAVE;
                endcase
            end
        endcase
    endfunction

    logic [15:0] shuffle_state;
    logic [2:0] remaining_modes, available_modes, eligible_modes;
    mode_t first_mode, second_mode, drawn_mode;

    // Shuffle in groups of three. Keep the next section ready for the
    // renderer, and avoid repeating a mode at the seam between groups.
    assign first_mode = shuffle_pick(3'b111, shuffle_state[2:0]);
    assign second_mode = shuffle_pick(3'b111 & ~mode_mask(first_mode), shuffle_state[5:3]);
    assign available_modes = (remaining_modes == 0) ? 3'b111 : remaining_modes;
    assign eligible_modes = (remaining_modes == 0)
                          ? available_modes & ~mode_mask(upcoming_section.mode)
                          : available_modes;
    assign drawn_mode = shuffle_pick(eligible_modes, shuffle_state[10:8]);

    always_ff @(posedge clk) begin
        if (rst) shuffle_state <= 16'h1ace;
        else if (phase == COMMIT)
            shuffle_state <= (shuffle_state >> 1) ^ (shuffle_state[0] ? 16'hb400 : 16'h0000);
    end

    always_comb begin
        next_vel = velocity;
        case (mode)
            CUBE: begin
                if (pos_q == GROUND_Q && (action_held || action_pending || action_press))
                    next_vel = -42;
                else next_vel = velocity + 2;
            end

            SHIP: begin
                if (action_held && velocity > -16) next_vel = velocity - 1;
                if (!action_held && velocity < 16) next_vel = velocity + 1;
            end

            WAVE: next_vel = action_held ? -16 : 16;
            default: next_vel = 0;
        endcase

        next_pos = pos_q + next_vel;
        if ((mode == CUBE || mode == SHIP) && next_pos >= GROUND_Q) begin
            next_pos = fixed_t'(GROUND_Q);
            next_vel = 0;
        end
    end

    // State and section registers remain stable until COMMIT. The renderer
    // gives up the level port for three slots during vertical blanking.
    world_t left_x, right_x, apex_x, level_x;
    logic floor_hazard, blocked;
    logic [8:0] candidate_y;

    assign left_x = next_x - 13'(RADIUS);
    assign right_x = next_x + 13'(RADIUS);
    assign apex_x = left_x + {8'd0, (5'd15 - left_x[4:0])};
    always_comb begin
        case (phase)
            LEFT:  level_x = left_x;
            RIGHT: level_x = right_x;
            APEX:  level_x = apex_x;
            default: level_x = query_x;
        endcase
    end
    dash_level level (.clk, .query_x(level_x), .endless, .section, .upcoming_section, .level_tile);
    assign candidate_y = candidate_pos[10:2];
    assign floor_hazard = level_tile.spike || mode == WAVE ||
                          (mode == SHIP && level_tile.floor_y < FLOOR_Y);
    assign blocked = candidate_y <= level_tile.roof + RADIUS ||
                     (floor_hazard && candidate_y + RADIUS >= level_tile.floor_y);

    // Each response belongs to the previous clock's address. Ignore the
    // third response when the next apex falls outside the hitbox.
    always_ff @(posedge clk) begin
        if (rst) begin
            phase <= IDLE;
            hit <= 0;
        end else case (phase)
            IDLE: if (accept) begin
                start_endless <= endless_pending || endless_press;
                start_run <= restart_pending || restart_press || endless_pending || endless_press;
                held_q <= action_held;
                candidate_pos <= next_pos;
                candidate_vel <= next_vel;
                hit <= 0;
                phase <= LEFT;
            end
            LEFT: phase <= RIGHT;
            RIGHT: begin hit <= blocked; phase <= APEX; end
            APEX: begin hit <= hit || blocked; phase <= DRAIN; end
            DRAIN: begin
                hit <= hit || (apex_x <= right_x && blocked);
                phase <= COMMIT;
            end
            default: phase <= IDLE;
        endcase
    end

    // Keep the zigzag behind the wave. Save one point every four pixels
    // and use the slope to fill in the gaps.
    // Both endpoints count. Entry Y is 240 and each move is +/-4 pixels,
    // so the two low bits of every stored Y are zero.
    localparam int HISTORY_DEPTH = PLAYER_X / STEP_X + 1;
    logic [7:0] history [0:HISTORY_DEPTH-1];
    logic [5:0] newest, age, read_addr;
    world_t distance_x;
    logic [9:0] sample_point;
    logic [1:0] backstep;

    assign backstep = 2'd0 - query_x[1:0];
    // Round toward the newer endpoint. Only the 160 pixels behind the
    // player and the player column can contribute to the visible trail.
    assign distance_x = player_x - query_x;
    assign age = distance_x[7:2];
    assign read_addr = (distance_x > PLAYER_X) ? 6'd0 :
                       (newest >= age) ? newest - age :
                       6'(HISTORY_DEPTH + newest - age);
    assign sample_point = {history[read_addr], 2'b00};
    assign trail_y = sample_point[9] ? sample_point[8:0] + backstep
                                     : sample_point[8:0] - backstep;

    // Select the write transaction before the array so synthesis sees one
    // synchronous write port. The renderer still needs an asynchronous read.
    logic seed_wave, advance, enter_wave, history_we;
    logic [5:0] history_addr;
    logic [9:0] history_data;

    assign seed_wave = (start_endless && first_mode == WAVE) ||
                       (!start_run && state == PLAY && section_wrap && upcoming_section.mode == WAVE);
    assign advance = !start_run && state == PLAY && !section_wrap && !hit;
    assign enter_wave = !endless && next_x == WAVE_X;
    assign history_we = !rst && phase == COMMIT && (seed_wave || (advance && (enter_wave || mode == WAVE)));
    assign history_addr = (seed_wave || enter_wave || newest == HISTORY_DEPTH-1)
                        ? 6'd0 : newest + 6'd1;
    assign history_data = (seed_wave || enter_wave) ? {1'b0, 9'(ENTRY_Q/4)} : {held_q, candidate_y};

    always_ff @(posedge clk)
        if (history_we) history[history_addr] <= history_data[9:2];

    always_ff @(posedge clk) begin
        if (rst) newest <= 0;
        else if (history_we) newest <= history_addr;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= READY;
            section <= {CUBE, 1'b0};
            upcoming_section <= {CUBE, 1'b0};
            endless <= 0;
            remaining_modes <= 0;
            player_x <= 13'(START_X);
            pos_q <= fixed_t'(GROUND_Q);
            velocity <= 0;
            cube_angle <= 0;
            spin_div <= 0;
            action_pending <= 0;
            restart_pending <= 0;
            endless_pending <= 0;
        end else begin
            // Catch taps that happen between frames.
            if (action_press) action_pending <= 1;
            if (restart_press) restart_pending <= 1;
            if (endless_press) endless_pending <= 1;

            if (accept) begin
                action_pending <= 0;
                restart_pending <= 0;
                endless_pending <= 0;
            end
            if (phase == COMMIT) begin
                if (start_run) begin
                    state <= PLAY;
                    endless <= start_endless;
                    section <= start_endless ? {first_mode, shuffle_state[6]} : {CUBE, 1'b0};
                    upcoming_section <= {second_mode, shuffle_state[7]};
                    remaining_modes <= 3'b111 & ~mode_mask(first_mode) & ~mode_mask(second_mode);
                    player_x <= start_endless ? '0 : 13'(START_X);
                    pos_q <= start_endless && first_mode != CUBE ? fixed_t'(ENTRY_Q) : fixed_t'(GROUND_Q);
                    velocity <= 0;
                    cube_angle <= 0;
                    spin_div <= 0;
                end else if (state == PLAY) begin
                    if (section_wrap) begin
                        // Start the new section in a safe spot with zero vertical speed.
                        section <= upcoming_section;
                        upcoming_section <= {drawn_mode, shuffle_state[11]};
                        remaining_modes <= available_modes & ~mode_mask(drawn_mode);
                        player_x <= 0;
                        pos_q <= upcoming_section.mode == CUBE ? fixed_t'(GROUND_Q) : fixed_t'(ENTRY_Q);
                        velocity <= 0;
                        cube_angle <= 0;
                        spin_div <= 0;
                    end else if (hit) state <= CRASH;
                    else begin
                        player_x <= next_x;
                        pos_q <= candidate_pos;
                        velocity <= candidate_vel;

                        if (!endless && (next_x == SHIP_X || next_x == WAVE_X)) begin
                            section.mode <= (next_x == SHIP_X) ? SHIP : WAVE;
                            pos_q <= fixed_t'(ENTRY_Q);
                            velocity <= 0;
                        end

                        if (mode == CUBE && candidate_pos < GROUND_Q) begin
                            spin_div <= spin_div + 1'b1;
                            if (&spin_div) cube_angle <= cube_angle + 1'b1;
                        end else begin
                            spin_div <= 0;
                            cube_angle <= 0;
                        end

                        if (!endless && next_x == END_X) state <= COMPLETE;
                    end
                end
            end
        end
    end
endmodule
