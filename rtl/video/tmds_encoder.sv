module tmds_encoder (
    input logic clk,
    input logic rst,
    input logic active,
    input logic [7:0] data,
    input logic [1:0] control_bits,
    output logic [9:0] symbol
);
    logic [8:0] qm, qm_q;
    logic [1:0] ctrl_q;
    logic active_q, use_xnor, invert;
    logic signed [4:0] balance, disparity;

    function automatic logic [3:0] ones(input logic [7:0] bits);
        logic [3:0] sum;
        sum = 0;
        for (int i=0; i<8; i++) sum += bits[i];
        return sum;
    endfunction

    always_comb begin
        // Pick XOR or XNOR to keep the bit transitions down.
        use_xnor = ones(data) > 4 || (ones(data) == 4 && !data[0]);
        qm[0] = data[0];
        for (int i=1; i<8; i++) qm[i] = qm[i-1] ^ data[i] ^ use_xnor;
        qm[8] = !use_xnor;

        balance = $signed({1'b0, ones(qm_q[7:0])}) - 5'sd4;
        if (disparity == 0 || balance == 0) invert = !qm_q[8];
        else invert = disparity[4] == balance[4];
    end

    always_ff @(posedge clk) begin
        qm_q <= qm;
        active_q <= active && !rst;
        ctrl_q <= rst ? 2'b00 : control_bits;

        if (rst || !active_q) begin
            disparity <= 0;
            case (rst ? 2'b00 : ctrl_q)
                2'b00: symbol <= 10'b1101010100;
                2'b01: symbol <= 10'b0010101011;
                2'b10: symbol <= 10'b0101010100;
                2'b11: symbol <= 10'b1010101011;
            endcase
        end else begin
            symbol <= {invert, qm_q[8], qm_q[7:0] ^ {8{invert}}};

            // Track the balance in half-bit units. Count the two header bits too.
            disparity <= disparity + (invert ? -balance : balance)
                       + $signed({4'd0,invert}) + $signed({4'd0,qm_q[8]}) - 5'sd1;
        end
    end
endmodule
