// One tile lookup per clock, shared between scanout and vertical blanking.
// All section origins and shifts are multiples of the 32-pixel tile width.
module dash_level (
    input logic clk,
    input dash_pkg::world_t query_x,
    input logic endless,
    input dash_pkg::section_t section, upcoming_section,
    output dash_pkg::terrain_t level_tile
);
    import dash_pkg::*;

    // The package map is evaluated at elaboration, never on the read path.
    // Roof heights fit in eight bits. Spikes use the local column below.
    function automatic logic [17:0] descriptor(input logic [7:0] index);
        terrain_t t;
        t = terrain({index,5'b0});
        return {t.roof[7:0],t.floor_y,t.spike};
    endfunction

    (* rom_style = "block" *) logic [17:0] tiles [0:255];
    initial begin
        for (int i=0; i<256; i++) tiles[i] = descriptor(i[7:0]);
    end

    section_t layout;
    logic [7:0] addr, local_tile, origin;
    always_comb begin
        layout = query_x[SECTION_X_BITS] ? upcoming_section : section;
        local_tile = 8'(query_x[SECTION_X_BITS-1:5]) - (layout.shifted ? 8'd4 : 8'd0);
        case (layout.mode)
            CUBE: origin = 8'(START_X >> 5);
            SHIP: origin = 8'(SHIP_X >> 5);
            default: origin = 8'(WAVE_X >> 5);
        endcase
        addr = query_x[12:5];
        if (endless) begin
            // Tile zero is flat, including wrapped negative camera coordinates.
            if (query_x >= 2*SECTION_WIDTH || local_tile < 10 || local_tile >= 50)
                addr = 0;
            else addr = origin + local_tile;
        end
    end

    logic [17:0] word_q;
    logic [3:0] slope_q;
    always_ff @(posedge clk) begin
        word_q <= tiles[addr];
        slope_q <= query_x[4] ? ~query_x[3:0] : query_x[3:0];
    end
    assign level_tile.roof = {1'b0,word_q[17:10]};
    assign level_tile.floor_y = word_q[0] ? 9'(FLOOR_Y-1) - {4'b0,slope_q,1'b0} : word_q[9:1];
    assign level_tile.spike = word_q[0];
endmodule
