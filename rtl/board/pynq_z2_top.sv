// PYNQ-Z2 wrapper. Only the Xilinx clocking and serializers live here. The
// game, video timing, buttons and TMDS encoding are in logic_dash_core.
module pynq_z2_top (
    input wire sysclk,
    input wire [2:0] btn,
    output wire hdmi_clk_p,
    output wire hdmi_clk_n,
    output wire [2:0] hdmi_d_p,
    output wire [2:0] hdmi_d_n
);
    wire clk, serial_clk, rst;

    video_clocks clocks (
        .sysclk,
        .pixel_clk(clk),
        .serial_clk,
        .pixel_rst(rst)
    );

    wire [29:0] tmds;

    logic_dash_core core (
        .clk,
        .rst,
        .btn,
        .tmds
    );

    for (genvar i=0; i<3; i++) begin : lanes
        tmds_lane lane (
            .pixel_clk(clk),
            .serial_clk,
            .rst,
            .symbol(tmds[i*10+:10]),
            .pad_p(hdmi_d_p[i]),
            .pad_n(hdmi_d_n[i])
        );
    end

    // Five low bits and five high bits give us one clock cycle per pixel.
    tmds_lane clock_lane (
        .pixel_clk(clk),
        .serial_clk,
        .rst,
        .symbol(10'b1111100000),
        .pad_p(hdmi_clk_p),
        .pad_n(hdmi_clk_n)
    );
endmodule
