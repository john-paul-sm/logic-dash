module logic_dash_player_top (
    input logic clk,
    input logic rst,
    input logic frame_tick,
    input logic action_held,
    input logic action_press,
    input logic restart_press,
    input logic endless_press,
    input logic [9:0] x,
    input logic [9:0] y,
    output logic [23:0] rgb,
    output dash_pkg::state_t state,
    output logic endless,
    output logic [8:0] player_y
);
    import dash_pkg::*;

    section_t section, upcoming_section;
    world_t player_x, world_x;
    logic [8:0] trail_y;
    fixed_t velocity;
    logic [2:0] cube_angle;

    dash_game game (
        .clk,
        .rst,
        .frame_tick,
        .action_held,
        .action_press,
        .restart_press,
        .endless_press,
        .trail_query_x(world_x),
        .trail_y,
        .state,
        .mode(),
        .endless,
        .section,
        .upcoming_section,
        .player_x,
        .player_y,
        .velocity,
        .cube_angle
    );

    dash_renderer #(.KEYBOARD(1)) renderer (
        .clk,
        .x,
        .y,
        .player_x,
        .player_y,
        .trail_y,
        .endless,
        .section,
        .upcoming_section,
        .state,
        .velocity,
        .cube_angle,
        .world_x,
        .rgb
    );
endmodule
