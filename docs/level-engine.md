# Sharing the level between rendering and collision

This page records the Phase 4 architecture and comparison. The [routed SKY130 results](sky130.md) cover the full portable core, including this scheduler.

The board needs a terrain sample every visible pixel. The game needs three samples per move, once per frame. The raster leaves 45 × 800 = 36,000 pixel clocks for vertical blanking. The [game controller](../rtl/game/dash_game.sv) uses three of those slots to read the same [level ROM](../rtl/game/dash_level.sv) that supplies the renderer.

## Memory layout

The existing map in `dash_pkg.terrain` initializes 256 descriptors, one per 32-pixel tile. This is read-only content. Change the map and rebuild to change the level. It has no runtime write or upload interface.

| Bits | Meaning |
| --- | --- |
| 17–10 | Roof Y, unsigned 0–255 |
| 9–1 | Floor Y, unsigned 0–511 |
| 0 | Spike flag |

The 4,608 logical bits occupy one RAMB18E1 on the PYNQ-Z2. The low five X bits determine a spike's mirrored slope. The ROM word and slope are registered together. For Classic, the address is X divided by 32. Endless chooses the current or queued section, subtracts four tiles for a shifted layout and translates tiles 10–49 to the corresponding Classic origin. Other positions select flat tile zero, including the wrapped left edge at section entry.

The design assumes tile-aligned origins, flat tile zero, the current spike shape and roofs below 256. The exhaustive level test compares each address with the earlier pixel-coordinate function, so edits that violate those assumptions need corresponding changes in the decoder.

## One frame transaction

The table names the phase **before** each rising edge. A read issued at one edge is available for the next. The controller has a single shared contact predicate.

| Edge | Phase | Operation |
| --- | --- | --- |
| N | IDLE with frame_tick | Capture the proposed fixed-point position, velocity, held direction and start requests. Consume pending events. |
| N+1 | LEFT | Issue the left-edge address. |
| N+2 | RIGHT | Test the left sample and issue the right-edge address. |
| N+3 | APEX | Accumulate the right result and issue the next spike-tip address. |
| N+4 | DRAIN | Include the tip only if it lies inside the hitbox. Return the port to the renderer. |
| N+5 | COMMIT | Update state, shuffle and any wave-history write together. Return to IDLE. |

At 25.1953125 MHz the extra five periods take about 198.45 ns. The game still accepts one update per frame. The tick must be a one-clock pulse in blanking while idle. Wait for `busy` to clear before issuing the next frame request. Inputs arriving after capture remain pending for the next tick. Reset aborts an outstanding transaction. Endless still wins simultaneous starts and a section wrap still takes priority over a lethal contact.

The renderer queries the ROM in parallel with its first register stage and captures the response at stage two. The shared-port reads during collision occur in blanking, so their RGB results are ignored. No extra render stage or sync delay was added.

## Phase 3 vs Phase 4

Both routed runs use Vivado 2026.1, the same PYNQ-Z2 part, pixel clock, build Tcl flow and constraints. The [Phase 3 comparison](renderer.md) describes the preceding pipeline.

| FPGA metric | Phase 3 | Phase 4 |
| --- | ---: | ---: |
| Slice LUTs, including distributed memory | 1,940 | 1,101 |
| Slice registers | 390 | 426 |
| Distributed RAM LUTs | 14 | 14 |
| RAMB18E1 | 0 | 1 |
| DSPs | 1 | 1 |
| Worst setup slack | +20.964 ns | +27.701 ns |
| Worst hold slack | +0.122 ns | +0.055 ns |
| Total negative setup / hold slack | 0 / 0 ns | 0 / 0 ns |
| Data delay on worst setup path | 17.965 ns | 11.824 ns |

The worst setup path moved from `game/player_x_reg[4]` → `game/pos_q_reg[0]/R` to `display/x1_reg[0]` → `display/body2_reg/D`. The shorter delay compares different endpoints at a fixed clock target. The new minimum hold margin occurs inside the start button counter. Four output delays remain unspecified. The existing DSP pipeline and PS7 DRC warnings remain. A routed bitstream is not evidence of physical HDMI operation.

## Reproduce the checks

Run from a Vivado-enabled PowerShell session at the repository root.

```powershell
vivado -mode batch -source scripts/test.tcl -tclargs tb_level tb_game tb_video tb_board frames trace
if ($LASTEXITCODE) { throw 'Simulation failed' }
./scripts/check_frames.ps1 -Trace
vivado -mode batch -source scripts/test.tcl -tclargs tb_inputs
vivado -mode batch -source scripts/build.tcl
```

- `tb_level` checks 8,192 X coordinates in Classic and all 36 pairs of current and upcoming Endless layouts. All 303,104 comparisons passed. The reference and the ROM share the source map. This checks decoding and translation, not the artistic intent of the map.
- `tb_game` records the same fields as Phase 3 at the end of each transaction. The 15,829 records and six complete RGB captures matched their reference hashes. Extra scheduler tests run after the trace closes. They check that a new tap survives a busy interval and that reset cancels a pending result. The bench checks for premature state changes and enforces the five-clock deadline.
- `tb_video` and `tb_board` passed the timing generator, encoder, startup and serialized HUD checks. `tb_inputs` passed with the production button filters and verified that the update completes in blanking. It simulated 48.58 ms in 15 min 36 s.
- In Vivado, use `tb_game` and add `dut/phase`, `dut/level_x`, `dut/level/addr`, `level_tile`, `dut/candidate_y`, `dut/blocked`, `dut/hit`, `busy` and `player_x`. Find X=524 on the late-jump test. The candidate bottom is 386. The left and right floors at 399 and 401 clear it. The tip at 385 causes CRASH, leaving X at 524.

Under WSL2, run `bash scripts/check_renderer.sh` and `bash scripts/check_collision.sh`. The renderer proof compares the ROM-fed pipeline to the original renderer for both text configurations during scanout. The collision proof compares the accumulated hit before commit with the three parallel Phase 3 predicates for one idle-start transaction, reset low, with arbitrary initial game state and changing inputs. It checks the comparator result for the captured candidate, not the full physics or a complete playthrough. A negative control substituting the left address for the right in an isolated copy failed the proof as expected.

## SKY130 portability

The table records an earlier comparison of game and renderer together. The current `bash scripts/synth_game.sh core` in WSL2 maps a larger [portable core](sky130.md) with revised cell exclusions. The standalone renderer takes a terrain input, so comparing renderer area alone would omit the moved lookup.

| Combined game and renderer, SKY130 HD typical 1.8 V, 25 °C | Phase 3 | Phase 4 |
| --- | ---: | ---: |
| Mapped flip-flops | 867 | 918 |
| Estimated standard-cell area | 49,623.84 µm² | 46,340.69 µm² |

The synthesis wrapper takes external raster coordinates and uses the same text configuration for both runs. Phase 4 also exports busy. Both builds exclude FPGA clocks, pads, serializers and raster generation. The FPGA ROM hint does not instantiate a vendor primitive. Yosys maps the constant table into standard-cell logic in this experiment. No hard memory macro was used. Before layout, decide whether to retain this logic or use a characterized memory with matching read latency and initialization. These figures exclude wiring, clock distribution and physical verification.
