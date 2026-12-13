module tmds_lane (
    input wire pixel_clk,
    input wire serial_clk,
    input wire rst,
    input wire [9:0] symbol,
    output wire pad_p,
    output wire pad_n
);
    wire shift1, shift2, serial;

    // The expansion serializer feeds the last two bits to the main serializer.
    OSERDESE2 #(
        .DATA_RATE_OQ("DDR"),
        .DATA_WIDTH(10),
        .SERDES_MODE("SLAVE"),
        .DATA_RATE_TQ("BUF"),
        .TRISTATE_WIDTH(1)
    ) upper_bits (
        .CLK(serial_clk),
        .CLKDIV(pixel_clk),
        .RST(rst),
        .OCE(1'b1),
        .D1(1'b0),
        .D2(1'b0),
        .D3(symbol[8]),
        .D4(symbol[9]),
        .D5(1'b0),
        .D6(1'b0),
        .D7(1'b0),
        .D8(1'b0),
        .SHIFTIN1(1'b0),
        .SHIFTIN2(1'b0),
        .SHIFTOUT1(shift1),
        .SHIFTOUT2(shift2),
        .OQ(),
        .OFB(),
        .TFB(),
        .TQ(),
        .TBYTEOUT(),
        .TCE(1'b0),
        .T1(1'b0),
        .T2(1'b0),
        .T3(1'b0),
        .T4(1'b0),
        .TBYTEIN(1'b0)
    );

    OSERDESE2 #(
        .DATA_RATE_OQ("DDR"),
        .DATA_WIDTH(10),
        .SERDES_MODE("MASTER"),
        .DATA_RATE_TQ("BUF"),
        .TRISTATE_WIDTH(1)
    ) lower_bits (
        .CLK(serial_clk),
        .CLKDIV(pixel_clk),
        .RST(rst),
        .OCE(1'b1),
        .D1(symbol[0]),
        .D2(symbol[1]),
        .D3(symbol[2]),
        .D4(symbol[3]),
        .D5(symbol[4]),
        .D6(symbol[5]),
        .D7(symbol[6]),
        .D8(symbol[7]),
        .SHIFTIN1(shift1),
        .SHIFTIN2(shift2),
        .OQ(serial),
        .SHIFTOUT1(),
        .SHIFTOUT2(),
        .OFB(),
        .TFB(),
        .TQ(),
        .TBYTEOUT(),
        .TCE(1'b0),
        .T1(1'b0),
        .T2(1'b0),
        .T3(1'b0),
        .T4(1'b0),
        .TBYTEIN(1'b0)
    );

    OBUFDS buffer_out (
        .I(serial),
        .O(pad_p),
        .OB(pad_n)
    );
endmodule
