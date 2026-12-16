`timescale 1ns/1ps
module tb_board;
    bit sysclk;
    always #4 sysclk = !sysclk;
    wire hdmi_clk_p, hdmi_clk_n;
    wire [2:0] hdmi_d_p, hdmi_d_n;
    pynq_z2_top board (.btn(3'b000), .*);

    // Observe the encoder's registered data-enable, including startup, before
    // the pad decoder has acquired a clock. Sample after nonblocking updates.
    task automatic check_first_line;
        int run_length;
        wait (board.rst === 1'b0);
        @(negedge board.clk);
        while (board.core.channels[0].encoder.active_q === 1'b0)
            @(negedge board.clk);
        run_length = 0;
        while (board.core.channels[0].encoder.active_q === 1'b1) begin
            run_length++;
            @(negedge board.clk);
        end
        if (run_length != 640)
            $fatal(1,"First active run was %0d pixels, expected 640",run_length);
        repeat (160) begin
            if (board.core.channels[0].encoder.active_q !== 1'b0)
                $fatal(1,"First blanking interval shorter than 160");
            @(negedge board.clk);
        end
        if (board.core.channels[0].encoder.active_q !== 1'b1)
            $fatal(1,"Missing second active line");
    endtask
    bit startup_done;
    initial begin
        check_first_line();
        startup_done = 1;
    end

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
    int col, row;
    bit blank;
    logic [23:0] expected;
    initial begin
        wait (board.rst === 1'b0);
        repeat (64) @(negedge hdmi_clk_p);
        first_edge=$realtime;
        @(negedge hdmi_clk_p);
        period_ns=$realtime-first_edge;
        if (period_ns < 39.5 || period_ns > 39.9) $fatal(1,"Pixel clock %f",period_ns);
        // Sample the actual differential output, LSB first, at bit centers.
        // Acquisition starts inside line zero. Align to the first blank-to-
        // active transition, then check through the progress bar on row 23.
        col = -1;
        while (row < 24) begin
            @(negedge hdmi_clk_p);
            #(period_ns/20);
            for (int b=0; b<10; b++) begin
                if (b!=0) #(period_ns/10);
                if (hdmi_d_n !== ~hdmi_d_p || hdmi_clk_n !== !hdmi_clk_p)
                    $fatal(1,"Differential output");
                for (int c=0; c<3; c++) lane[c][b]=hdmi_d_p[c];
            end
            if (lane[2] == 10'b1101010100) begin
                blank = 1;
                if (row > 0 && (col < 640 || col >= 800 ||
                    lane[0] !== ((col >= 656 && col < 752) ? 10'b0101010100 : 10'b1010101011)))
                    $fatal(1,"Misplaced control at (%0d,%0d)",col,row);
                if (lane[1] !== lane[2]) $fatal(1,"Wrong blanking");
                case (lane[0])
                    10'b0101010100: if (row > 0) sync_low++;
                    10'b1010101011: if (row > 0) porch++;
                    default: $fatal(1,"Wrong blue control symbol");
                endcase
            end else begin
                if (blank) begin
                    if (row > 0 && col != 800) $fatal(1,"Short scanline %0d",row);
                    row++;
                    col = 0;
                    blank = 0;
                end
                if (col >= 640) $fatal(1,"Active video past column 639");
                expected = row >= 23 && col >= 95 && col < 545 ? 24'h30415c : 24'h0c1426;
                if ({decode(lane[2]),decode(lane[1]),decode(lane[0])} !== expected)
                    $fatal(1,"Wrong RGB at HDMI pads (%0d,%0d)",col,row);
                if (row > 0 && row < 24) visible++;
            end
            if (row > 0) col++;
        end
        if (visible!=23*640 || sync_low!=23*96 || porch!=23*64 || !button_done || !startup_done)
            $fatal(1,"HDMI line or input filter mismatch");
        // Inject loss of the digital lock indication during active video.
        // This exercises reset recovery, not analog MMCM behavior.
        wait (board.core.x == 320);
        force board.clocks.locked = 1'b0;
        repeat (5) @(negedge board.clk);
        if (board.rst !== 1 || board.core.x !== 0 || board.core.y !== 0)
            $fatal(1,"Raster did not reset on lock loss");
        release board.clocks.locked;
        check_first_line();
        $display("PASS tb_board");
        $finish;
    end
    initial begin #1000000; $fatal(1,"Timeout checking HDMI startup or recovery"); end
endmodule
