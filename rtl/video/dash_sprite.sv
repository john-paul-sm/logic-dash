module dash_sprite (
    input logic signed [5:0] dx,
    input logic signed [5:0] dy,
    input dash_pkg::mode_t mode,
    input dash_pkg::fixed_t velocity,
    input logic [2:0] angle,
    output logic body,
    output logic detail
);
    import dash_pkg::*;

    // Rotate the pixel offset back into the sprite's own coordinates.
    logic signed [9:0] u, v, sum, diff, sx, sy;

    always_comb begin
        sx = 10'(dx);
        sy = 10'(dy);

        // Approximate the 45-degree sine and cosine with 11/16.
        sum = ((sx+sy)*11) >>> 4;
        diff = ((sy-sx)*11) >>> 4;

        u = sx; v = sy;
        body = 0; detail = 0;
        case (mode)
            CUBE: begin
                case (angle)
                    1: begin u = sum; v = diff; end
                    2: begin u = sy; v = -sx; end
                    3: begin u = diff; v = -sum; end
                    4: begin u = -sx; v = -sy; end
                    5: begin u = -sum; v = -diff; end
                    6: begin u = -sy; v = sx; end
                    7: begin u = -diff; v = sum; end
                    default: ;
                endcase

                body = u >= -9 && u <= 9 && v >= -9 && v <= 9;
            end

            SHIP: begin
                // Give the ship two tilt angles each way as it climbs or dives.
                if (velocity < -10) begin u = sx - (sy >>> 1); v = sy + (sx >>> 1); end
                else if (velocity < -3) begin u = sx - (sy >>> 2); v = sy + (sx >>> 2); end
                else if (velocity > 10) begin u = sx + (sy >>> 1); v = sy - (sx >>> 1); end
                else if (velocity > 3) begin u = sx + (sy >>> 2); v = sy - (sx >>> 2); end

                // Just a rhombus here. From the center, go 14 pixels across and 7 up or down.
                body = (u < 0 ? -u : u) + 2 * (v < 0 ? -v : v) <= 14;
            end

            WAVE: begin
                v = velocity < 0 ? sy + (sx >>> 1) : sy - (sx >>> 1);
                body = sx >= -7 && sx <= 10 && 2*v <= 10-sx && -2*v <= 10-sx;
                detail = sx == -4;
            end
            default: ;
        endcase
    end
endmodule
