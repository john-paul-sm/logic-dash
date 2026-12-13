module button_filter #(parameter int STABLE_CYCLES = 126000) (
    input logic clk,
    input logic rst,
    input logic pin,
    output logic held,
    output logic pressed
);
    (* ASYNC_REG = "TRUE" *) logic [1:0] sync_ff;
    logic [$clog2(STABLE_CYCLES+1)-1:0] count;

    always_ff @(posedge clk) sync_ff <= {sync_ff[0], pin};

    // Give the button time to settle, then pulse pressed once.
    always_ff @(posedge clk) begin
        pressed <= 0;
        if (rst) begin
            count <= 0;
            held <= 0;
        end else if (sync_ff[1] == held) count <= 0;
        else if (count == STABLE_CYCLES-1) begin
            held <= sync_ff[1];
            pressed <= sync_ff[1];
            count <= 0;
        end else count <= count + 1'b1;
    end
endmodule
