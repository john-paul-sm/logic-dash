// Compare arbitrary successive pixels against the pre-pipeline renderer.
// Compare the ROM and renderer against the original combinational lookup.
module renderer_equiv #(parameter bit KEYBOARD = 0) (
    input logic clk,
    input logic [9:0] x, y,
    input dash_pkg::world_t player_x,
    input logic [8:0] player_y, trail_y,
    input logic endless,
    input dash_pkg::section_t section, upcoming_section,
    input dash_pkg::state_t state,
    input dash_pkg::fixed_t velocity,
    input logic [2:0] cube_angle,
    output logic mismatch
);
    import dash_pkg::*;
    world_t world_x, ref_x;
    logic [23:0] rgb, ref_rgb;
    logic [23:0] delayed [0:RENDER_STAGES-2];
    terrain_t level_tile;
    dash_level level (.clk, .query_x(world_x), .endless, .section, .upcoming_section, .level_tile);

    dash_renderer #(.KEYBOARD(KEYBOARD)) pipelined (.*);
    reference_renderer #(.KEYBOARD(KEYBOARD)) original (.world_x(ref_x), .rgb(ref_rgb), .*);

    always_ff @(posedge clk) begin
        delayed[0] <= ref_rgb;
        for (int i=1; i<RENDER_STAGES-1; i++)
            delayed[i] <= delayed[i-1];
    end
    // History is queried immediately, even though the color arrives later.
    assign mismatch = world_x != ref_x || rgb != delayed[RENDER_STAGES-2];
endmodule
