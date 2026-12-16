`timescale 1ns/1ps
module tb_level;
    import dash_pkg::*;
    bit clk, endless;
    world_t query_x;
    section_t section, upcoming_section;
    terrain_t level_tile;
    dash_level dut (.*);
    always #5 clk = !clk;

    // The Phase 3 pixel-coordinate function is the reference for the new
    // tile-address translation, including wrapping and shifted previews.
    initial begin
        for (int layout=0; layout<=36; layout++) begin
            endless = layout < 36;
            section = section_t'(endless ? layout/6 : 0);
            upcoming_section = section_t'(layout%6);
            for (int x=0; x<8192; x++) begin
                query_x = world_t'(x);
                @(posedge clk); #1;
                if (level_tile !== course_terrain(query_x,endless,section,upcoming_section))
                    $fatal(1,"Level mismatch layout=%0d x=%0d got=%h",layout,x,level_tile);
            end
        end
        $display("PASS tb_level");
        $finish;
    end
endmodule
