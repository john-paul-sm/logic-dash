module dash_game (
    input  logic clk,
    input  logic rst,
    input  logic frame_tick,
    input  logic action_held,
    input  logic action_press,
    input  logic restart_press,
    input  dash_pkg::world_t trail_query_x,
    output logic [8:0] trail_y,
    output dash_pkg::state_t state,
    output dash_pkg::mode_t mode,
    output dash_pkg::world_t player_x,
    output logic [8:0] player_y,
    output dash_pkg::fixed_t velocity,
    output logic [2:0] cube_angle
);
    import dash_pkg::*;
    fixed_t pos_q, next_pos, next_vel;
    world_t next_x;
    logic action_pending, restart_pending, hit;
    logic [1:0] spin_div;
    logic [8:0] next_y;
    assign player_y = pos_q[10:2];
    assign next_y = next_pos[10:2];
    assign next_x = player_x + 13'(STEP_X);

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
        if (mode == CUBE && next_pos >= GROUND_Q) begin
            next_pos = fixed_t'(GROUND_Q);
            next_vel = 0;
        end
    end

    // Edges cover gate boundaries. Also test the apex when a spike peak
    // falls inside the hitbox. The ordinary cube floor supports landing.
    function automatic logic blocked(input world_t wx, input logic [8:0] cy,
                                     input mode_t m);
        terrain_t t;
        t = terrain(wx);
        return (cy <= t.roof + RADIUS) ||
               ((m != CUBE || t.spike) && cy + RADIUS >= t.floor_y);
    endfunction
    world_t left_x, right_x, apex_x;
    assign left_x = next_x - 13'(RADIUS);
    assign right_x = next_x + 13'(RADIUS);
    assign apex_x = left_x + {8'd0, (5'd15 - left_x[4:0])};
    assign hit = blocked(left_x, next_y, mode) || blocked(right_x, next_y, mode)
               || (apex_x <= right_x && blocked(apex_x, next_y, mode));

    // Each ring entry stores the end of a four-pixel segment and its slope.
    // The visible history is 160 pixels, smaller than the 256-pixel ring.
    // World-coordinate validity in the renderer masks unwritten/old entries.
    logic [9:0] history [0:63];
    logic [9:0] sample_point;
    logic [1:0] backstep;
    assign backstep = 2'd0 - trail_query_x[1:0];
    assign sample_point = history[6'(trail_query_x[7:2] + (|trail_query_x[1:0]))];
    assign trail_y = sample_point[9] ? sample_point[8:0] + backstep
                                     : sample_point[8:0] - backstep;
    always_ff @(posedge clk) begin
        if (!rst && frame_tick && state == PLAY && !(restart_pending || restart_press)) begin
            if (next_x == WAVE_X)
                history[next_x[7:2]] <= {1'b0, 9'(ENTRY_Q/4)};
            else if (mode == WAVE && !hit)
                history[next_x[7:2]] <= {action_held, next_y};
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= READY;
            mode <= CUBE;
            player_x <= 13'(START_X);
            pos_q <= fixed_t'(GROUND_Q);
            velocity <= 0;
            cube_angle <= 0;
            spin_div <= 0;
            action_pending <= 0;
            restart_pending <= 0;
        end else begin
            if (action_press) action_pending <= 1;
            if (restart_press) restart_pending <= 1;
            if (frame_tick) begin
                action_pending <= 0;
                restart_pending <= 0;
                if (restart_pending || restart_press) begin
                    state <= PLAY;
                    mode <= CUBE;
                    player_x <= 13'(START_X);
                    pos_q <= fixed_t'(GROUND_Q);
                    velocity <= 0;
                    cube_angle <= 0;
                    spin_div <= 0;
                end else if (state == PLAY) begin
                    if (hit) state <= CRASH;
                    else begin
                        player_x <= next_x;
                        pos_q <= next_pos;
                        velocity <= next_vel;
                        if (next_x == SHIP_X || next_x == WAVE_X) begin
                            mode <= (next_x == SHIP_X) ? SHIP : WAVE;
                            pos_q <= fixed_t'(ENTRY_Q);
                            velocity <= 0;
                        end
                        if (mode == CUBE && next_pos < GROUND_Q) begin
                            spin_div <= spin_div + 1'b1;
                            if (&spin_div) cube_angle <= cube_angle + 1'b1;
                        end else begin
                            spin_div <= 0;
                            cube_angle <= 0;
                        end
                        if (next_x == END_X) state <= COMPLETE;
                    end
                end
            end
        end
    end
endmodule
