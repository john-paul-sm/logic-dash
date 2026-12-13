`timescale 1ns/1ps
module tb_board;
    bit sysclk;
    always #4 sysclk = !sysclk;
    wire hdmi_clk_p, hdmi_clk_n;
    wire [2:0] hdmi_d_p, hdmi_d_n;
    pynq_z2_top board (.btn(3'b000), .*);

    bit pin, rst_button=1, button_done;
    wire held, pressed;
    button_filter #(.STABLE_CYCLES(5)) button
        (.clk(sysclk), .rst(rst_button), .pin, .held, .pressed);
    initial begin
        repeat (4) @(negedge sysclk);
        rst_button=0; pin=1;
        repeat (2) @(negedge sysclk);
        pin=0;
        repeat (8) begin
            @(negedge sysclk);
            if (held || pressed) $fatal(1,"Accepted contact bounce");
        end
        pin=1;
        repeat (7) @(negedge sysclk);
        if (!held || !pressed) $fatal(1,"Missed press");
        @(negedge sysclk);
        if (!held || pressed) $fatal(1,"Repeated press");
        pin=0;
        repeat (7) @(negedge sysclk);
        if (held || pressed) $fatal(1,"Missed release");
        button_done=1;
    end

    function automatic logic [7:0] decode(input logic [9:0] word);
        logic [7:0] qm;
        qm = word[7:0] ^ {8{word[9]}};
        return qm ^ (qm<<1) ^ {{7{!word[8]}},1'b0};
    endfunction
    realtime first_edge, period_ns;
    logic [9:0] lane [0:2];
    int visible, sync_low, porch;
    initial begin
        wait (board.rst === 1'b0);
        repeat (64) @(negedge hdmi_clk_p);
        first_edge=$realtime;
        @(negedge hdmi_clk_p);
        period_ns=$realtime-first_edge;
        if (period_ns < 39.5 || period_ns > 39.9) $fatal(1,"Pixel clock %f",period_ns);
        // Sample the actual differential output, LSB first, at bit centers.
        // Two full scanlines at the top of the title screen have a solid HUD.
        repeat (1600) begin
            @(negedge hdmi_clk_p);
            #(period_ns/20);
            for (int b=0; b<10; b++) begin
                if (b!=0) #(period_ns/10);
                if (hdmi_d_n !== ~hdmi_d_p || hdmi_clk_n !== !hdmi_clk_p)
                    $fatal(1,"Differential output");
                for (int c=0; c<3; c++) lane[c][b]=hdmi_d_p[c];
            end
            if (lane[2] == 10'b1101010100) begin
                if (lane[1] !== lane[2]) $fatal(1,"Wrong blanking");
                case (lane[0])
                    10'b0101010100: sync_low++;
                    10'b1010101011: porch++;
                    default: $fatal(1,"Wrong blue control symbol");
                endcase
            end else begin
                if ({decode(lane[2]),decode(lane[1]),decode(lane[0])} !== 24'h0c1426)
                    $fatal(1,"Wrong RGB at HDMI pads");
                visible++;
            end
        end
        if (visible!=1280 || sync_low!=192 || porch!=128 || !button_done)
            $fatal(1,"HDMI line or input filter mismatch");
        $display("PASS tb_board");
        $finish;
    end
    initial begin #120000; $fatal(1,"No complete HDMI scanlines"); end
endmodule
