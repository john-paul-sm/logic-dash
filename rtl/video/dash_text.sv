module dash_text (
    input logic [9:0] x,
    input logic [9:0] y,
    input dash_pkg::state_t state,
    input dash_pkg::mode_t mode,
    output logic ink
);
    import dash_pkg::*;
    // Five columns per glyph, top pixel in bit zero.
    function automatic logic [39:0] glyph(input logic [7:0] ch);
        case (ch)
            "A": return 40'h7e0909097e;
            "B": return 40'h7f49494936;
            "C": return 40'h3e41414122;
            "D": return 40'h7f4141221c;
            "E": return 40'h7f49494941;
            "F": return 40'h7f09090901;
            "G": return 40'h3e41495132;
            "H": return 40'h7f0808087f;
            "I": return 40'h00417f4100;
            "J": return 40'h2040413f01;
            "K": return 40'h7f08142241;
            "L": return 40'h7f40404040;
            "M": return 40'h7f020c027f;
            "N": return 40'h7f0408107f;
            "O": return 40'h3e4141413e;
            "P": return 40'h7f09090906;
            "R": return 40'h7f09192946;
            "S": return 40'h2649494932;
            "T": return 40'h01017f0101;
            "U": return 40'h3f4040403f;
            "V": return 40'h1f2040201f;
            "W": return 40'h7f2018207f;
            "Y": return 40'h0304780403;
            "0": return 40'h3e5149453e;
            "1": return 40'h00427f4000;
            "f": return 40'h087e090102;
            "p": return 40'h7c14141408;
            "g": return 40'h085454543c;
            "a": return 40'h2054545478;
            "d": return 40'h384444447f;
            "(": return 40'h001c224100;
            ")": return 40'h0041221c00;
            default: return 0;
        endcase
    endfunction

    // Eight pixels per character cell. Right padding keeps indexing constant.
    logic [127:0] line_text;
    logic [9:0] left, top, lx, ly;
    logic large_type, enabled;
    logic [7:0] ch;
    logic [39:0] dots;
    always_comb begin
        line_text = "CUBE            ";
        if (mode == SHIP) line_text = "SHIP            ";
        if (mode == WAVE) line_text = "WAVE            ";
        left = 16; top = 20; large_type = 0; enabled = 1;
        if (state != PLAY && y >= 170) begin
            if (y < 246) begin
                large_type = 1;
                top = 199;
                case (state)
                    READY: begin line_text = "fpg(ad)         "; left = 214; end
                    CRASH: begin line_text = "CRASH           "; left = 246; end
                    default: begin line_text = "LEVEL COMPLETE  "; left = 102; end
                endcase
            end else begin
                top = 260;
                case (state)
                    READY: begin line_text = "BTN1 TO START   "; left = 219; end
                    CRASH: begin line_text = "BTN1 TO RETRY   "; left = 219; end
                    default: begin line_text = "BTN1 TO RESTART "; left = 203; end
                endcase
            end
        end
        lx = (x-left) >> (large_type ? 2 : 1);
        ly = (y-top) >> (large_type ? 2 : 1);
        enabled = x >= left && y >= top && lx < 128 && lx[2:0] < 5 && ly < 7;
        ch = line_text[(15-lx[6:3])*8 +: 8];
        dots = glyph(ch);
        ink = enabled && dots[(4-lx[2:0])*8 + ly[2:0]];
    end
endmodule
