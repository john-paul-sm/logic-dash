module pynq_z2_top (
    input wire sysclk,
    input wire [2:0] btn,
    output wire hdmi_clk_p,
    output wire hdmi_clk_n,
    output wire [2:0] hdmi_d_p,
    output wire [2:0] hdmi_d_n
);
    import dash_pkg::*;

    wire clk, serial_clk, rst;

    video_clocks clocks (
        .sysclk,
        .pixel_clk(clk),
        .serial_clk,
        .pixel_rst(rst)
    );

    wire action, action_press, restart_press, endless_press;

    button_filter jump_button (
        .clk,
        .rst,
        .pin(btn[0]),
        .held(action),
        .pressed(action_press)
    );

    button_filter start_button (
        .clk,
        .rst,
        .pin(btn[1]),
        .held(),
        .pressed(restart_press)
    );

    button_filter endless_button (
        .clk,
        .rst,
        .pin(btn[2]),
        .held(),
        .pressed(endless_press)
    );

    wire [9:0] x, y;
    wire active, hsync, vsync, frame_tick;

    video_timing timing (
        .clk,
        .rst,
        .x,
        .y,
        .active,
        .hsync,
        .vsync,
        .frame_tick
    );

    state_t state;
    section_t section, upcoming_section;
    terrain_t level_tile;
    wire busy;
    wire endless;
    world_t player_x, world_x;
    wire [8:0] player_y, trail_y;
    fixed_t velocity;
    wire [2:0] cube_angle;

    dash_game game (
        .clk,
        .rst,
        .frame_tick,
        .action_held(action),
        .action_press,
        .restart_press,
        .endless_press,
        .query_x(world_x),
        .busy,
        .level_tile,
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

    wire [23:0] rgb;

    dash_renderer display (
        .clk,
        .x,
        .y,
        .player_x,
        .player_y,
        .trail_y,
        .endless,
        .section,
        .level_tile,
        .state,
        .velocity,
        .cube_angle,
        .world_x,
        .rgb
    );

    logic de_q, hs_q, vs_q;

    // Flush validity on reset. The game still uses the undelayed frame_tick.
    logic [2:0] timing_pipe [0:RENDER_STAGES-1];
    always_ff @(posedge clk) begin
        timing_pipe[0] <= rst ? 3'b011 : {active,hsync,vsync};
        for (int i=1; i<RENDER_STAGES; i++)
            timing_pipe[i] <= rst ? 3'b011 : timing_pipe[i-1];
    end
    assign {de_q,hs_q,vs_q} = timing_pipe[RENDER_STAGES-1];

    // The lanes go blue, green, red. Blue also carries sync during blanking.
    for (genvar i=0; i<3; i++) begin : channels
        wire [9:0] symbol;

        tmds_encoder encoder (
            .clk,
            .rst,
            .active(de_q),
            .data(rgb[i*8+:8]),
            .control_bits(i == 0 ? {vs_q,hs_q} : 2'b00),
            .symbol
        );

        tmds_lane lane (
            .pixel_clk(clk),
            .serial_clk,
            .rst,
            .symbol,
            .pad_p(hdmi_d_p[i]),
            .pad_n(hdmi_d_n[i])
        );
    end

    // Five low bits and five high bits give us one clock cycle per pixel.
    tmds_lane clock_lane (
        .pixel_clk(clk),
        .serial_clk,
        .rst,
        .symbol(10'b1111100000),
        .pad_p(hdmi_clk_p),
        .pad_n(hdmi_clk_n)
    );
endmodule
