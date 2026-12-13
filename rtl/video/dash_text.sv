module dash_text #(parameter bit KEYBOARD = 0) (
    input logic [9:0] x,
    input logic [9:0] y,
    input dash_pkg::state_t state,
    output logic ink
);
    import dash_pkg::*;

    // Each letter is five columns. Bit zero is the top pixel of a column.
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
            "2": return 40'h4261514946;
            default: return 0;
        endcase
    endfunction

    // Give each character eight pixels. Pad with spaces to keep the same indexing.
    logic [127:0] line_text;
    logic [9:0] left, top, lx, ly;
    logic large_type, enabled;
    logic [7:0] ch;
    logic [39:0] dots;

    always_comb begin
        large_type = y < 246;
        if (large_type) begin
            top = 199;
            case (state)
                READY: begin line_text = "LOGIC DASH      "; left = 166; end
                CRASH: begin line_text = "CRASH           "; left = 246; end
                default: begin line_text = "LEVEL COMPLETE  "; left = 102; end
            endcase
        end else if (y < 266) begin
            top = 246;
            line_text = KEYBOARD ? "ENTER CLASSIC   " : "BTN1 CLASSIC    ";
            left = KEYBOARD ? 219 : 227;
        end else begin
            top = 270;
            line_text = KEYBOARD ? "E ENDLESS       " : "BTN2 ENDLESS    ";
            left = KEYBOARD ? 251 : 227;
        end

        lx = (x-left) >> (large_type ? 2 : 1);
        ly = (y-top) >> (large_type ? 2 : 1);
        enabled = state != PLAY && x >= left && y >= top && lx < 128 && lx[2:0] < 5 && ly < 7;
        ch = line_text[(15-lx[6:3])*8 +: 8];
        dots = glyph(ch);
        ink = enabled && dots[(4-lx[2:0])*8 + ly[2:0]];
    end
endmodule
