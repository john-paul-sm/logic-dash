module video_clocks (
    input wire sysclk,
    output wire pixel_clk,
    output wire serial_clk,
    output wire pixel_rst
);
    wire feedback, feedback_buf, pixel_raw, serial_raw, locked;

    // 125 MHz x 16.125 / 2 gives a 1007.8125 MHz VCO.
    // The serializer clock runs five times faster than the pixel clock.
    MMCME2_BASE #(
        .CLKIN1_PERIOD(8.0),
        .DIVCLK_DIVIDE(2),
        .CLKFBOUT_MULT_F(16.125),
        .CLKOUT0_DIVIDE_F(40.0),
        .CLKOUT1_DIVIDE(8)
    ) mmcm (
        .CLKIN1(sysclk),
        .RST(1'b0),
        .PWRDWN(1'b0),
        .CLKFBIN(feedback_buf),
        .CLKFBOUT(feedback),
        .CLKOUT0(pixel_raw),
        .CLKOUT1(serial_raw),
        .LOCKED(locked),
        .CLKFBOUTB(),
        .CLKOUT0B(),
        .CLKOUT1B(),
        .CLKOUT2(),
        .CLKOUT2B(),
        .CLKOUT3(),
        .CLKOUT3B(),
        .CLKOUT4(),
        .CLKOUT5(),
        .CLKOUT6()
    );

    BUFG fb_buf (
        .I(feedback),
        .O(feedback_buf)
    );

    BUFG pix_buf (
        .I(pixel_raw),
        .O(pixel_clk)
    );

    BUFG ser_buf (
        .I(serial_raw),
        .O(serial_clk)
    );

    // Wait for the clocks to lock, then release reset on a pixel clock edge.
    (* ASYNC_REG = "TRUE" *) logic [2:0] release_ff = 3'b111;

    always_ff @(posedge pixel_clk or negedge locked)
        if (!locked) release_ff <= '1;
        else release_ff <= {release_ff[1:0], 1'b0};

    assign pixel_rst = release_ff[2];
endmodule
