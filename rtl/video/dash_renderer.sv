module dash_renderer (
    input logic clk,
    input logic [9:0] x,
    input logic [9:0] y,
    input dash_pkg::world_t player_x,
    input logic [8:0] player_y,
    input logic [8:0] trail_y,
    input dash_pkg::mode_t mode,
    input dash_pkg::state_t state,
    input dash_pkg::fixed_t velocity,
    input logic [2:0] cube_angle,
    output dash_pkg::world_t world_x,
    output logic [23:0] rgb
);
    import dash_pkg::*;
    logic [23:0] color, accent;
    logic [12:0] progress;
    terrain_t tile;
    assign progress = player_x - 13'(START_X);
    assign world_x = progress + x;
    assign tile = terrain(world_x);
    logic signed [10:0] dx, dy;
    assign dx = $signed({1'b0,x}) - 11'(PLAYER_X);
    assign dy = $signed({1'b0,y}) - $signed({2'b00,player_y});
    logic body, detail, ink;
    dash_sprite sprite (
        .dx(dx[5:0]),
        .dy(dy[5:0]),
        .mode,
        .velocity,
        .angle(cube_angle),
        .body,
        .detail
    );
    dash_text letters (
        .x,
        .y,
        .state,
        .mode,
        .ink
    );

    logic [9:0] distant_x, ridge;
    assign distant_x = x + progress[11:2];
    wire [6:0] ridge_height = distant_x[6:0] ^ {7{distant_x[7]}};
    assign ridge = 10'd330 - ridge_height;
    logic portal, finish_line;
    assign portal = (world_x >= SHIP_X-6 && world_x <= SHIP_X+6) ||
                    (world_x >= WAVE_X-6 && world_x <= WAVE_X+6);
    assign finish_line = world_x >= END_X && world_x < END_X+16;
    always_comb begin
        case (mode)
            CUBE: accent = 24'h55f5c5;
            SHIP: accent = 24'hffc05c;
            default: accent = 24'he49aff;
        endcase
        color = (y < 180) ? 24'h10182e : 24'h15213b;
        if (distant_x[5:0] == 11 && y[5:0] == {1'b0,distant_x[9:6],1'b1})
            color = 24'h647797;
        if (y >= ridge) color = 24'h203653;
        if (y >= ridge+48) color = 24'h29435c;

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
        if (mode == WAVE && world_x >= WAVE_X && world_x <= player_x &&
            y+2 >= trail_y && y <= trail_y+2)
            color = y == trail_y ? 24'hfff4ff : accent;
        if (dx >= -18 && dx <= 18 && dy >= -18 && dy <= 18 && body)
            color = detail ? 24'h143547 : accent;

        if (y < 52) begin
            color = 24'h0c1426;
            if (x >= 164 && x < 614 && y >= 23 && y < 31)
                color = (x-164 < (progress >> 4)) ? accent : 24'h30415c;
            if ((x == 313 || x == 463) && y >= 20 && y < 34) color = 24'h8597aa;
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
