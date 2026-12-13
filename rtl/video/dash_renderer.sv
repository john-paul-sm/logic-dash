module dash_renderer #(parameter bit KEYBOARD = 0) (
    input logic clk,
    input logic [9:0] x,
    input logic [9:0] y,
    input dash_pkg::world_t player_x,
    input logic [8:0] player_y,
    input logic [8:0] trail_y,
    input logic endless,
    input dash_pkg::section_t section,
    input dash_pkg::section_t upcoming_section,
    input dash_pkg::state_t state,
    input dash_pkg::fixed_t velocity,
    input logic [2:0] cube_angle,
    output dash_pkg::world_t world_x,
    output logic [23:0] rgb
);
    import dash_pkg::*;

    localparam int PROGRESS_WIDTH = (END_X - START_X) >> 4;
    localparam int PROGRESS_LEFT = (640 - PROGRESS_WIDTH) / 2;

    logic [23:0] color, accent;
    logic [12:0] progress;
    logic [9:0] progress_fill;
    terrain_t tile;

    assign progress = endless ? player_x : player_x - 13'(START_X);
    assign progress_fill = endless ? 10'((int'(progress) * PROGRESS_WIDTH) >> SECTION_X_BITS)
                                   : 10'(progress >> 4);
    assign world_x = player_x - 13'(PLAYER_X) + x;
    assign tile = course_terrain(world_x, endless, section, upcoming_section);

    logic signed [10:0] dx, dy;

    assign dx = $signed({1'b0,x}) - 11'(PLAYER_X);
    assign dy = $signed({1'b0,y}) - $signed({2'b00,player_y});

    logic body, detail, ink;

    dash_sprite sprite (
        .dx(dx[5:0]),
        .dy(dy[5:0]),
        .mode(section.mode),
        .velocity,
        .angle(cube_angle),
        .body,
        .detail
    );

    dash_text #(.KEYBOARD(KEYBOARD)) letters (
        .x,
        .y,
        .state,
        .ink
    );

    logic portal, finish_line;
    logic [SECTION_X_BITS-1:0] section_pixel;

    assign section_pixel = world_x[SECTION_X_BITS-1:0];
    assign portal = endless ? (section_pixel <= 6 || section_pixel >= SECTION_WIDTH-6) :
                             ((world_x >= SHIP_X-6 && world_x <= SHIP_X+6) ||
                              (world_x >= WAVE_X-6 && world_x <= WAVE_X+6));
    assign finish_line = !endless && world_x >= END_X && world_x < END_X+16;

    always_comb begin
        case (section.mode)
            CUBE: accent = 24'h55f5c5;
            SHIP: accent = 24'hffc05c;
            default: accent = 24'he49aff;
        endcase
        color = 24'h10182e;

        if (portal && y >= ROOF_Y && y < FLOOR_Y)
            color = (y[3] ^ world_x[2]) ? 24'he9c4ff : 24'h9f58dc;
        if (finish_line) color = (world_x[3] ^ y[3]) ? 24'hfff2cf : 24'h4a5267;

        if (y <= tile.roof || y >= tile.floor_y) begin
            color = (world_x[4] ^ y[4]) ? 24'h26364b : 24'h2b3c52;
            if (y <= tile.roof && y+3 > tile.roof) color = accent;
            if (y >= tile.floor_y && y < tile.floor_y+3) color = accent;
            if (tile.spike && y >= tile.floor_y && y < FLOOR_Y)
                color = y < tile.floor_y+4 ? 24'hffedce : 24'hff7365;
        end

        // Draw only the trail between the wave portal and the player.
        if (section.mode == WAVE && (endless || world_x >= WAVE_X) && world_x <= player_x &&
            y+2 >= trail_y && y <= trail_y+2)
            color = y == trail_y ? 24'hfff4ff : accent;
        if (dx >= -18 && dx <= 18 && dy >= -18 && dy <= 18 && body) begin
            if (section.mode == CUBE) color = 24'hffffff;
            else color = detail ? 24'h143547 : accent;
        end

        if (y < 52) begin
            color = 24'h0c1426;
            if (x >= PROGRESS_LEFT && x < PROGRESS_LEFT + PROGRESS_WIDTH && y >= 23 && y < 31)
                color = (x - PROGRESS_LEFT < progress_fill) ? accent : 24'h30415c;
        end

        if (state != PLAY && x >= 64 && x < 576 && y >= 168 && y < 303) begin
            color = 24'h121c32;
            if (y < 172 || y >= 299)
                color = state == CRASH ? 24'hff7365 : accent;
        end

        if (ink) color = 24'hf3f4ec;
    end

    always_ff @(posedge clk) rgb <= color;
endmodule
