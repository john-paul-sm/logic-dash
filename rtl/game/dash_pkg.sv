package dash_pkg;
    typedef enum logic [1:0] {READY, PLAY, CRASH, COMPLETE} state_t;
    typedef enum logic [1:0] {CUBE, SHIP, WAVE} mode_t;

    typedef logic [12:0] world_t;
    typedef logic signed [12:0] fixed_t; // Quarter pixels so the ship can ease into a climb or dive.

    // Registered stages from an input coordinate through the RGB output.
    localparam int RENDER_STAGES = 3;

    localparam int PLAYER_X = 160, FLOOR_Y = 416, ROOF_Y = 64;
    localparam int START_X = PLAYER_X, SHIP_X = 2560, WAVE_X = 4960, END_X = 7360;
    localparam int STEP_X = 4, RADIUS = 8;
    localparam int GROUND_Q = (FLOOR_Y - RADIUS) * 4;
    localparam int ENTRY_Q = 240 * 4;
    localparam int SECTION_X_BITS = 11;
    localparam int SECTION_WIDTH = 1 << SECTION_X_BITS;

    typedef struct packed {
        mode_t mode;
        logic shifted;
    } section_t;

    // The level uses 32-pixel tiles. Give each gate two tiles.
    typedef struct packed {
        logic [8:0] roof, floor_y;
        logic spike;
    } terrain_t;

    localparam terrain_t FLAT_TERRAIN = {9'(ROOF_Y), 9'(FLOOR_Y), 1'b0};

    function automatic terrain_t terrain(input world_t wx);
        terrain_t t;
        logic [4:0] slope;

        t = FLAT_TERRAIN;
        slope = wx[4] ? ~wx[4:0] : wx[4:0];

        case (wx[12:5])
            16, 25, 26, 37, 48, 49, 59, 69, 70: begin
                t.spike = 1'b1;
                t.floor_y = 9'(FLOOR_Y - 1) - {slope,1'b0};
            end
            91,92:   begin t.roof = 104; t.floor_y = 270; end
            103,104: begin t.roof = 210; t.floor_y = 370; end
            115,116: begin t.roof = 130; t.floor_y = 278; end
            128,129: begin t.roof = 220; t.floor_y = 366; end
            141,142: begin t.roof = 120; t.floor_y = 260; end
            167,168: begin t.roof = 100; t.floor_y = 250; end
            179,180: begin t.roof = 214; t.floor_y = 366; end
            191,192: begin t.roof = 142; t.floor_y = 274; end
            202,203: begin t.roof = 212; t.floor_y = 352; end
            214,215: begin t.roof = 108; t.floor_y = 242; end
            223,224: begin t.roof = 170; t.floor_y = 310; end
            default: ;
        endcase

        return t;
    endfunction

    function automatic terrain_t course_terrain(
        input world_t wx,
        input logic endless,
        input section_t section,
        input section_t upcoming_section
    );
        section_t layout;
        world_t offset, local_x;

        if (!endless) return terrain(wx);

        // The outgoing section's last 160 pixels are flat. The next
        // section can already be on screen when the player nears a portal.
        if (wx >= 2*SECTION_WIDTH) return FLAT_TERRAIN;
        layout = (wx < SECTION_WIDTH) ? section : upcoming_section;
        local_x = world_t'(wx[SECTION_X_BITS-1:0]) - (layout.shifted ? 13'd128 : 13'd0);
        if (local_x < 320 || local_x >= 1600) return FLAT_TERRAIN;

        case (layout.mode)
            CUBE: offset = world_t'(START_X);
            SHIP: offset = world_t'(SHIP_X);
            default: offset = world_t'(WAVE_X);
        endcase
        return terrain(local_x + offset);
    endfunction
endpackage
