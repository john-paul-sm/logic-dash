# Pipelining the renderer

The cycle-by-cycle comparison below covers the renderer. The [SKY130 implementation](sky130.md) also tests the encoded TMDS outputs and checks the electrical limits of the routed nets.

The slowest setup path in the [Phase 2 build](wave-history.md) started at raster Y, went through the sprite body test and ended at the RGB register. The new design splits that work across three rising edges. A new coordinate enters on every edge.

| Edge for pixel P | Work captured |
| --- | --- |
| N | Screen, world and sprite coordinates, game state, progress fill and the trail sample for P |
| N+1 | Terrain lookup, sprite and font results, portal and finish patterns, trail, HUD and panel flags |
| N+2 | Final RGB after layer priority selection |

The history query still uses the current input coordinate. Delaying that address would associate a trail height with the wrong pixel. Later stages use only registered values. This keeps different game states from mixing when new inputs arrive.

`RENDER_STAGES` in [dash_pkg](../rtl/game/dash_pkg.sv) describes the fixed structure. Changing it alone does not add or remove hardware stages in the renderer. The [board top](../rtl/board/pynq_z2_top.sv) delays active, H sync and V sync by that many registers. Reset flushes the control stages to blanking with inactive syncs. Only the control pipeline needs reset. The game continues to sample the original frame tick at (0,480).

## Results

Both builds used Vivado 2026.1, xc7z020clg400-1, the same build script and XDC, and a nominal 25.1953125 MHz pixel clock.

| Post-route FPGA metric | Phase 2 | Phase 3 |
| --- | ---: | ---: |
| Worst setup slack | +19.278 ns | +20.964 ns |
| Worst hold slack | +0.122 ns | +0.122 ns |
| Total negative setup / hold slack | 0 / 0 ns | 0 / 0 ns |
| Data delay on worst setup path | 20.316 ns | 17.965 ns |
| Slice LUTs, including memory | 1,966 | 1,940 |
| Slice registers | 259 | 390 |
| Distributed RAM LUTs | 14 | 14 |
| BRAM tiles / DSPs | 0 / 1 | 0 / 1 |

The new worst path runs from `game/player_x_reg[4]/C` to `game/pos_q_reg[0]/R`. The two path delays describe different endpoints. The design gained timing margin at the existing clock rate. Neither run establishes maximum frequency. Both reports list four missing output delays and four DRC warnings involving the progress multiplier and PS7. The display interface still needs physical validation.

## Checking the result

1. Run the three shorter benches with the [README command](../README.md#testing) and then `.\scripts\check_frames.ps1`. All three passed. All six PPM files matched the same reference as Phase 2. The board bench checks the first line, the progress bar at the simulated differential pads and recovery after simulated lock loss. The long button bench was not repeated for this renderer change.
2. From WSL, run `bash scripts/check_renderer.sh` with Git history, sv2v and the local OpenLane image used by the synthesis script. The reference renderer at `ebcbb49` was identical to the Phase 2 renderer. [The comparison](../sim/formal/renderer_equiv.sv) delays reference RGB by two cycles and compares the history address without delay. The historical proof passed for both text configurations. The current proof uses the board labels and includes the shift-and-add progress calculation for Endless. It checks arbitrary two-state inputs over the full feed-forward pipeline depth, with arbitrary starting registers. It shares the sprite, font and terrain functions and does not cover the board or game controller.
3. In the game testbench, the frame capture skips the initial fill cycles and drains the final two samples without advancing gameplay.

For the gameplay comparison, isolated copies of both benches recorded the following concatenation in hexadecimal one nanosecond after every rising edge with `frame_tick` asserted, without frame captures.

```systemverilog
{state, endless, section, upcoming_section, player_x, dut.pos_q, velocity,
 cube_angle, dut.spin_div, dut.shuffle_state, dut.remaining_modes,
 dut.action_pending, dut.restart_pending, dut.endless_pending}
```

All 15,829 records matched. This covers the scripted Classic and Endless routes, starts, resets, crashes and boundary cases. The trail memory is checked separately against the game bench's uncompressed history.

## SKY130 tradeoff

Run `bash scripts/synth_game.sh renderer` under WSL with the [same tools and library](wave-history.md#sky130-comparison-under-wsl2). This maps only the renderer hierarchy, including text and sprites. Use the **top module** area in `build/sky130-renderer-*/synthesis.log`. The table below predates the new cell exclusions and the current ROM interface.

| SKY130 HD, typical 1.8 V and 25 °C | Phase 2 | Phase 3 |
| --- | ---: | ---: |
| Mapped flip-flops | 24 | 153 |
| Estimated cell area | 13,137.60 µm² | 15,602.46 µm² |

The additional registers cost about 18.8% in mapped renderer area. The RTL uses portable synchronous logic. The [physical implementation](sky130.md) includes the aligned timing controls inside the portable core. These synthesis estimates exclude placement, clock distribution, wiring and physical verification.
