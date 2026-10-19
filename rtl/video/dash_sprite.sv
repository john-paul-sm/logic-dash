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
    // Inverse map the screen pixel to local sprite coordinates.
    logic signed [9:0] u, v, sum, diff, sx, sy;
    always_comb begin
        sx = 10'(dx);
        sy = 10'(dy);
        // 11/16 approximates sin(45 degrees) and cos(45 degrees).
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
                detail = (u >= -6 && u <= 6 && v >= -6 && v <= 6) &&
                         (u == -6 || u == 6 || v == -6 || v == 6 ||
                          (u >= 1 && u <= 3 && v >= -3 && v <= -1));
            end
            SHIP: begin
                // Two pitch bands each side of horizontal.
                if (velocity < -10) begin u = sx - (sy >>> 1); v = sy + (sx >>> 1); end
                else if (velocity < -3) begin u = sx - (sy >>> 2); v = sy + (sx >>> 2); end
                else if (velocity > 10) begin u = sx + (sy >>> 1); v = sy - (sx >>> 1); end
                else if (velocity > 3) begin u = sx + (sy >>> 2); v = sy - (sx >>> 2); end
                body = u >= -12 && u <= 14 && v >= -6 && v <= 7 &&
                       u + 2*v <= 15 && u - 2*v <= 15;
                detail = (v <= 0 && v >= -4 && u >= -3 && u <= 4) || u == -9;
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
