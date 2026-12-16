// check_collision.sh exposes two internal wires in the proof netlist only.
// Compare the scheduled response before commit, even when a portal overrides it.
module collision_equiv (
    input logic clk, frame_tick, action_held, action_press, restart_press, endless_press,
    input dash_pkg::world_t query_x,
    output logic busy, mismatch
);
    import dash_pkg::*;
    logic hit, endless;
    logic [8:0] candidate_y;
    world_t player_x;
    section_t section, upcoming_section;
    dash_game game (
        .clk, .rst(1'b0), .frame_tick, .action_held, .action_press,
        .restart_press, .endless_press, .query_x, .busy, .hit, .candidate_y,
        .endless, .player_x, .section, .upcoming_section
    );

    function automatic logic contact(input world_t x);
        terrain_t t;
        logic hazard;
        t = course_terrain(x, endless, section, upcoming_section);
        hazard = t.spike || section.mode == WAVE ||
                 (section.mode == SHIP && t.floor_y < FLOOR_Y);
        return candidate_y <= t.roof + RADIUS ||
               (hazard && candidate_y + RADIUS >= t.floor_y);
    endfunction

    world_t left, right, tip;
    assign left = player_x + 13'(STEP_X) - 13'(RADIUS);
    assign right = player_x + 13'(STEP_X) + 13'(RADIUS);
    assign tip = left + {8'd0, (5'd15 - left[4:0])};
    assign mismatch = hit != (contact(left) || contact(right) ||
                              (tip <= right && contact(tip)));
endmodule
