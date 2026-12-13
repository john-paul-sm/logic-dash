module video_timing (
    input logic clk,
    input logic rst,
    output logic [9:0] x,
    output logic [9:0] y,
    output logic active,
    output logic hsync,
    output logic vsync,
    output logic frame_tick
);
    always_ff @(posedge clk) begin
        if (rst) begin
            x <= 0;
            y <= 0;
        end else if (x == 799) begin
            x <= 0;
            y <= (y == 524) ? 10'd0 : y + 1'b1;
        end else x <= x + 1'b1;
    end

    assign active = x < 640 && y < 480;
    assign hsync = !(x >= 656 && x < 752);
    assign vsync = !(y >= 490 && y < 492);

    // Update the game once the visible part of the frame is done.
    assign frame_tick = x == 0 && y == 480;
endmodule
