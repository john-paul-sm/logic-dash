# How much hardware does the wave trail take?

The table below measures the original storage refactor. The [physical implementation](sky130.md) includes the 41-entry ring and checks the routed design for antenna, slew and fanout violations.

The wave moves four pixels horizontally and four vertically per update. The original ring in this comparison stored a nine-bit endpoint and one direction bit in each of 64 entries. Its low address bits wrapped every 256 pixels.

Today's [dash_game.sv](../rtl/game/dash_game.sv) keeps 41 endpoints including both ends of the 160-pixel span. Starting at Y=240 and moving by ±4 leaves the two low Y bits zero. Seven height bits and one direction bit per entry take 328 bits. The new pointer wraps at row 40. Compared with the earlier portable core under the same SKY130 cell exclusions, this reduced mapped area from 67,482 to 56,029 µm². On the FPGA, total LUTs grew by 42 while memory LUTs fell by two.

For example, a query at X=101 uses the endpoint at 104. If the wave was climbing and ended at Y=236, the trail three pixels earlier was at Y=239. The renderer uses that result during the same pixel cycle.

## What changed

The previous code assigned either `history[0]` or `history[next_x[7:2]]` in separate branches. The new version selects one address, one data word and one write enable before the clocked assignment. An Endless wave starts at address zero. Classic seeds the slot corresponding to the wave portal. An ordinary accepted wave movement records the direction and next height. A crash leaves history untouched.

The independent read remains combinational. A synchronous block RAM read would require an extra pipeline stage or advance address generation, including compensating for the latency of the other pixel layers and sync signals. The [Yosys memory guide](https://yosyshq.readthedocs.io/projects/yosys/en/latest/using_yosys/synthesis/memory.html) illustrates these port patterns. The mapping below comes from Vivado.

## PYNQ-Z2 results

Both runs use Vivado 2026.1, `pynq_z2_top`, the same constraints and the [same reset correction](baseline.md). For the older write structure use the version of `rtl/game/dash_game.sv` from `ebcbb49` in an isolated copy of the corrected design. Using the entire old revision would also revert the startup fix.

| Routed metric | Previous writes | Single write port |
| --- | ---: | ---: |
| Slice registers | 901 | 259 |
| Total slice LUTs | 2,258 | 1,966 |
| LUTs used as distributed RAM, included above | 0 | 14 |
| BRAM tiles / DSPs | 0 / 1 | 0 / 1 |
| Worst setup slack | +17.020 ns | +19.278 ns |
| Worst hold slack | +0.122 ns | +0.122 ns |
| Worst setup data path | 22.037 ns | 20.316 ns |

The register count fell by 642 across the whole FPGA. The array contains 640 bits, so the whole difference cannot be attributed to those bits alone. The worst setup path moved from player X to a history register in the previous run, to raster Y to RGB in the new run. These values compare two placements at the same clock target. They do not establish a maximum frequency. Four missing output delays and four DRC warnings remain as described in the baseline.

Run the README's bitstream build and inspect the distributed RAM mapping section of the synthesis log, then `build/utilization.rpt`, `build/timing.rpt` and `build/drc.rpt`. For functional checks, run the three shorter benches with `frames` and then `.\scripts\check_frames.ps1`. All three passed, and the six images matched the reference. The game bench also passed an expanded Endless check that stores one height for every pixel and compares every visible trail query across turns, ring wrap and section reuse. The longer button integration run was last performed before this change.

## SKY130 comparison under WSL2

Run `bash scripts/synth_game.sh` from the repo root in WSL2. The script uses sv2v v0.0.13 in the reference environment, Docker with the locally installed OpenLane 2.3.10 image, and Yosys 0.46. Set `PDK_ROOT` to the directory containing `sky130A` if it differs from `~/.local/share/logic-dash-eda/pdk`. The script writes the converted source, synthesis log and mapped netlist under `build/sky130-game-*`. The following historical numbers predate the current library exclusions.

| Game block only | Previous writes | Single write port |
| --- | ---: | ---: |
| SKY130 HD dfxtp_1 cells | 714 | 714 |
| Estimated mapped cell area (µm²) | 33,851.22 | 34,296.64 |

This comparison uses the typical 1.8 V, 25 °C Liberty library, with no SRAM macro or timing target. The standard-cell flow implements the storage with flip-flops in both cases. The new logic costs about 1.3% more mapped area. These numbers cover `dash_game` alone, while the FPGA totals include the display and board logic.

The [physical implementation](sky130.md) retains the asynchronous trail read and maps the array into standard cells.
