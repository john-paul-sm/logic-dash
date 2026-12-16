module dash_renderer (
    input logic clk,
    input logic [9:0] x,
    input logic [9:0] y,
    input dash_pkg::world_t player_x,
    input logic [8:0] player_y,
    input logic [8:0] trail_y,
    input logic endless,
    input dash_pkg::section_t section,
    input dash_pkg::terrain_t level_tile,
    input dash_pkg::state_t state,
    input dash_pkg::fixed_t velocity,
    input logic [2:0] cube_angle,
    output dash_pkg::world_t world_x,
    output logic [23:0] rgb
);
    import dash_pkg::*;

    localparam int PROGRESS_WIDTH = (END_X - START_X) >> 4;
    localparam int PROGRESS_LEFT = (640 - PROGRESS_WIDTH) / 2;

    // Stage 1. Query wave history with the current pixel. Capture the
    // corresponding data and game state before the next frame can change it.
    logic signed [10:0] dx, dy;
    world_t progress;
    logic [21:0] progress_wide, progress_scaled;
    logic [9:0] endless_fill;
    assign world_x = player_x - 13'(PLAYER_X) + x;
    assign dx = $signed({1'b0,x}) - 11'(PLAYER_X);
    assign dy = $signed({1'b0,y}) - $signed({2'b00,player_y});
    assign progress = endless ? player_x : player_x - 13'(START_X);
    assign progress_wide = {9'b0, progress};
    // Widen before shifting. 8191 * 512 fits in 22 bits.
    assign progress_scaled = (progress_wide << 9) - (progress_wide << 6) + (progress_wide << 1);
    // Keep the general scale if a future level changes the bar width.
    assign endless_fill = PROGRESS_WIDTH == 450 ? 10'(progress_scaled >> SECTION_X_BITS)
                      : 10'((int'(progress) * PROGRESS_WIDTH) >> SECTION_X_BITS);

    logic [9:0] x1, y1, fill1;
    world_t wx1;
    section_t section1;
    state_t state1;
    fixed_t velocity1;
    logic [2:0] angle1;
    logic signed [5:0] dx1, dy1;
    logic endless1, near1, history_valid1;
    logic [8:0] trail1;

    always_ff @(posedge clk) begin
        x1 <= x;
        y1 <= y;
        wx1 <= world_x;
        section1 <= section;
        endless1 <= endless;
        state1 <= state;
        velocity1 <= velocity;
        angle1 <= cube_angle;
        dx1 <= dx[5:0];
        dy1 <= dy[5:0];
        near1 <= dx >= -18 && dx <= 18 && dy >= -18 && dy <= 18;
        history_valid1 <= section.mode == WAVE && (endless || world_x >= WAVE_X) && world_x <= player_x;
        trail1 <= trail_y;
        fill1 <= endless ? endless_fill : 10'(progress >> 4);
    end

    // Stage 2. Evaluate each layer for the same sample. Only the tile,
    // row and small selection flags need to reach the final priority mux.
    logic body, detail, ink;
    dash_sprite sprite (
        .dx(dx1), .dy(dy1), .mode(section1.mode), .velocity(velocity1),
        .angle(angle1), .body, .detail
    );
    dash_text letters (
        .x(x1), .y(y1), .state(state1), .ink
    );

    logic [SECTION_X_BITS-1:0] section_pixel;
    assign section_pixel = wx1[SECTION_X_BITS-1:0];

    terrain_t tile2;
    mode_t mode2;
    logic [9:0] y2;
    logic portal2, finish2, portal_check2, finish_check2, tile_check2;
    logic trail2, center2, body2, detail2, ink2;
    logic bar2, filled2, panel2, crash2;
    always_ff @(posedge clk) begin
        // The level ROM reads world_x in parallel with stage 1.
        tile2 <= level_tile;
        mode2 <= section1.mode;
        y2 <= y1;
        portal2 <= endless1 ? (section_pixel <= 6 || section_pixel >= SECTION_WIDTH-6) :
                              ((wx1 >= SHIP_X-6 && wx1 <= SHIP_X+6) ||
                               (wx1 >= WAVE_X-6 && wx1 <= WAVE_X+6));
        finish2 <= !endless1 && wx1 >= END_X && wx1 < END_X+16;
        portal_check2 <= y1[3] ^ wx1[2];
        finish_check2 <= wx1[3] ^ y1[3];
        tile_check2 <= wx1[4] ^ y1[4];
        trail2 <= history_valid1 && y1+2 >= trail1 && y1 <= trail1+2;
        center2 <= y1 == trail1;
        body2 <= near1 && body;
        detail2 <= detail;
        bar2 <= x1 >= PROGRESS_LEFT && x1 < PROGRESS_LEFT + PROGRESS_WIDTH && y1 >= 23 && y1 < 31;
        filled2 <= x1 - PROGRESS_LEFT < fill1;
        panel2 <= state1 != PLAY && x1 >= 64 && x1 < 576 && y1 >= 168 && y1 < 303;
        crash2 <= state1 == CRASH;
        ink2 <= ink;
    end

    // Stage 3. Later layers override earlier ones. No live game inputs here.
    logic [23:0] color, accent;
    always_comb begin
        case (mode2)
            CUBE: accent = 24'h55f5c5;
            SHIP: accent = 24'hffc05c;
            default: accent = 24'he49aff;
        endcase
        color = 24'h10182e;

        if (portal2 && y2 >= ROOF_Y && y2 < FLOOR_Y)
            color = portal_check2 ? 24'he9c4ff : 24'h9f58dc;
        if (finish2) color = finish_check2 ? 24'hfff2cf : 24'h4a5267;

        if (y2 <= tile2.roof || y2 >= tile2.floor_y) begin
            color = tile_check2 ? 24'h26364b : 24'h2b3c52;
            if (y2 <= tile2.roof && y2+3 > tile2.roof) color = accent;
            if (y2 >= tile2.floor_y && y2 < tile2.floor_y+3) color = accent;
            if (tile2.spike && y2 >= tile2.floor_y && y2 < FLOOR_Y)
                color = y2 < tile2.floor_y+4 ? 24'hffedce : 24'hff7365;
        end

        if (trail2) color = center2 ? 24'hfff4ff : accent;
        if (body2) begin
            if (mode2 == CUBE) color = 24'hffffff;
            else color = detail2 ? 24'h143547 : accent;
        end

        if (y2 < 52) begin
            color = 24'h0c1426;
            if (bar2) color = filled2 ? accent : 24'h30415c;
        end
        if (panel2) begin
            color = 24'h121c32;
            if (y2 < 172 || y2 >= 299)
                color = crash2 ? 24'hff7365 : accent;
        end
        if (ink2) color = 24'hf3f4ec;
    end

    always_ff @(posedge clk) rgb <= color;
endmodule
