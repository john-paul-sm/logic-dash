`timescale 1ns/1ps
module tb_video;
    bit clk, rst, enable;
    always #5 clk = !clk;
    wire [9:0] x,y,symbol;
    wire active,hsync,vsync,frame_tick;
    logic [7:0] data;
    logic [1:0] control_bits;
    video_timing timing (.*);
    tmds_encoder enc (.active(enable), .*);
    int disparity, active_count, ticks, low_h, low_v;
    logic [7:0] qm, decoded_data;
    logic [9:0] codes [0:3];
    logic [7:0] prev_data;
    logic [1:0] prev_ctrl;
    bit prev_enable;
    bit expected_xor, expected_invert;
    int payload_balance;
    initial begin
        codes[0]=10'b1101010100; codes[1]=10'b0010101011;
        codes[2]=10'b0101010100; codes[3]=10'b1010101011;
        rst=1;
        repeat (3) @(negedge clk);
        rst=0;
        for (int i=0; i<800*525; i++) begin
            if (x !== 10'(i%800) || y !== 10'(i/800)) $fatal(1,"Raster order");
            // Counts alone cannot detect a translated sync pulse or frame enable.
            if (active !== (i%800 < 640 && i/800 < 480) ||
                hsync !== !(i%800 inside {[656:751]}) ||
                vsync !== !(i/800 inside {[490:491]}) ||
                frame_tick !== (i == 384000))
                $fatal(1,"Raster control at (%0d,%0d): active=%b hs=%b vs=%b tick=%b",
                       x,y,active,hsync,vsync,frame_tick);
            if (active) active_count++;
            if (!hsync) low_h++;
            if (!vsync) low_v++;
            if (frame_tick) begin
                ticks++;
                if (active) $fatal(1,"Update during active video");
            end
            if (i<4096) begin
                // Repeated words and changing bytes exercise both disparity signs.
                enable = (i%277)>3;
                control_bits = i%4;
                data = i[9] ? i[7:0] : {8{i[8]}};
            end else enable = 0;
            @(negedge clk);
            if (i<4097) begin
                if (!prev_enable) begin
                    if (symbol !== codes[prev_ctrl]) $fatal(1,"Control symbol");
                    disparity=0;
                end else begin
                    qm = symbol[7:0] ^ {8{symbol[9]}};
                    decoded_data = qm ^ (qm<<1) ^ { {7{!symbol[8]}},1'b0 };
                    if (decoded_data !== prev_data) $fatal(1,"TMDS decode");
                    // Decoding alone accepts either invert flag if the payload
                    // is complemented with it. Check the choice independently
                    // using the full running ones-minus-zeros difference.
                    expected_xor = $countones(prev_data) < 4 ||
                                   ($countones(prev_data) == 4 && prev_data[0]);
                    payload_balance = 2*$countones(qm)-8;
                    expected_invert = (disparity == 0 || payload_balance == 0)
                                      ? !expected_xor : (disparity * payload_balance > 0);
                    if (symbol[9:8] !== {expected_invert,expected_xor})
                        $fatal(1,"TMDS flags for %h at disparity %0d",prev_data,disparity);
                    disparity += 2*$countones(symbol)-10;
                    if (disparity < -8 || disparity > 8) $fatal(1,"TMDS disparity");
                end
            end
            prev_data=data; prev_ctrl=control_bits; prev_enable=enable;
        end
        if (active_count!=640*480 || ticks!=1 || low_h!=96*525 || low_v!=2*800 ||
            x!=0 || y!=0) $fatal(1,"Raster totals");
        $display("PASS tb_video");
        $finish;
    end
    initial begin prev_ctrl=0; control_bits=0; end
endmodule
