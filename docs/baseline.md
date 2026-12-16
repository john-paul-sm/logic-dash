# Logic Dash baseline and regression contract

These results describe Phase 1. The current six-bench suite includes the frame-commit and production input checks. See [the shared level engine](level-engine.md) for the transaction schedule and [SKY130](sky130.md) for the separate post-route electrical checks.

## Reproduce the comparison

The reference revision is `ebcbb49853e7ab67ab2797222052d6b657b927ef`. The December 15, 2026 runs used Vivado and XSim 2026.1 (build 6511674), part `xc7z020clg400-1`, top `pynq_z2_top`, and the checked-in XDC. The baseline was built from a clean Git archive. The corrected implementation uses the same flow with one RTL change in the top-level data enable. No clock, pin, movement or level changes were made.

For a clean baseline in a Vivado-enabled PowerShell session, choose an unused directory under `build`. These commands leave your current checkout in place.

```powershell
$ref = 'ebcbb49853e7ab67ab2797222052d6b657b927ef'
$dir = 'build/reference'
New-Item -ItemType Directory -Path $dir -ErrorAction Stop
git archive --format=zip --output="$dir/base.zip" $ref
Expand-Archive "$dir/base.zip" $dir
Push-Location $dir
try {
    vivado -mode batch -source scripts/test.tcl -tclargs frames
    if ($LASTEXITCODE) { throw 'Reference simulation failed' }
    vivado -mode batch -source scripts/build.tcl
    if ($LASTEXITCODE) { throw 'Reference implementation failed' }
} finally { Pop-Location }
./scripts/check_frames.ps1 "$dir/build/sim"
```

For the revised sources, run from the repository root. The build script replaces its generated reports and bitstream in `build`. Archive any results you need first.

```powershell
vivado -mode batch -source scripts/test.tcl -tclargs frames
if ($LASTEXITCODE) { throw 'Regression failed' }
./scripts/check_frames.ps1
vivado -mode batch -source scripts/build.tcl
if ($LASTEXITCODE) { throw 'Implementation failed' }
```

The original three benches passed on the reference. The revised runner supports selecting benches by name. For quick iteration use `-tclargs tb_game tb_video tb_board`. The longer `tb_inputs` run simulates about 49 ms of board time with the vendor primitives and is included when no bench list is supplied. Only compare fresh captures from a successful run with `frames` enabled. Hashes cover six complete P6 RGB frames before encoding. Matching them preserves reference images, including any mistakes already present in that reference.

## Routed results

| Vivado metric | Reference | Startup correction |
| --- | ---: | ---: |
| Slice LUTs | 2,257 | 2,258 |
| Slice registers | 901 | 901 |
| LUTs used as memory | 0 | 0 |
| BRAM tiles / DSPs | 0 / 1 | 0 / 1 |
| Worst setup slack | +18.391 ns | +17.020 ns |
| Worst hold slack | +0.122 ns | +0.122 ns |
| Total negative / hold slack | 0 / 0 ns | 0 / 0 ns |
| Worst setup data path | 21.248 ns | 22.037 ns |
| Routing portion of that path | 16.168 ns | 14.551 ns |
| Bitstream generation | Passed | Passed |

Both worst setup paths start at `game/player_x_reg[2]`. The reference passes through `trail_y[3]` and ends at `display/rgb_reg[8]/D`. The revised path ends at `game/history_reg[23][0]/R`. These are different paths from two placements. The slack difference of −1.371 ns does not isolate the delay of the reset gate. Both runs meet the specified internal timing constraints.

Read `build/timing.rpt` (Check Timing, Design Timing Summary and detailed paths), `build/utilization.rpt` and `build/drc.rpt` together. Both runs report four outputs without output delay constraints and three excepted button inputs. DPIP-1, DPOP-1 and DPOP-2 concern the progress multiplier. ZPS7-1 flags the absent processing system. The external clock/data timing budget and boot configuration still need review. These runs do not establish physical HDMI operation, metastability margins or board reliability.

## Behavioral contract

The raster visits 800 × 525 slots at a nominal 25.1953125 MHz. The first 640 × 480 are visible. H sync is low on columns 656–751 and V sync on rows 490–491. The game samples a single frame enable at (0,480). The visible image is generated a pixel at a time. RGB and the corresponding timing flags must advance together.

| Situation | Required outcome |
| --- | --- |
| Reset or simulated loss of lock | Restart at (0,0). The first active run at the encoder lasts 640 cycles, followed by 160 blank cycles. |
| Classic and Endless requested in one frame | Endless wins. A start request overrides ordinary movement. |
| Grounded cube, press on the update edge | Set velocity to −42 and position to 1590 quarter-pixels. Clear the pending bit. |
| Short airborne tap | Consume at the next update. No extra jump on landing. A continuously held button may retrigger. |
| Lethal floor contact at Endless wrap | Portal wins. Enter the previewed section at X=0 and zero vertical velocity. |
| Normal spike contact | Freeze at the previous safe position in CRASH. A tip between the hitbox edges counts. |

The current flight layouts intentionally remain unchanged for this phase. A repeating hold/release/release/hold pattern stabilizes ship height around 239–240. From wave entry, two held updates then alternating held/released keep Y at 228–232. These patterns clear the present gates in the geometry analysis. A successful scripted route does not demonstrate adaptive steering difficulty.

## Regression coverage

All four revised benches passed in XSim. The three shorter benches ran together with frame capture. The six SHA-256 digests matched the reference. The separate production input run reached 48.5824 ms of simulated time in 16 min 39 s of wall time on the test machine. No physical board test was performed.

| Bench | What to inspect |
| --- | --- |
| [tb_game](../sim/tb_game.sv) | READY glyph foreground and background, same-edge and pending taps, airborne expiry, collision at candidate (528,378) with safe X=524, simultaneous starts and the Endless floor/portal tie. Existing checks include the 1,800-update route, history interpolation and 24 Endless sections. |
| [tb_video](../sim/tb_video.sv) | Exact controls at all 420,000 slots, wrap, TMDS decode, control words, XOR/XNOR choice, inversion and running disparity. The encoder stimulus is separate from the raster. |
| [tb_board](../sim/tb_board.sv) | Startup and recovery at encoder input, simulated differential pads, 23 complete lines after alignment, sync placement and the progress bar at columns 95–544 on row 23. The reduced filter instance exercises bounce independently. |
| [tb_inputs](../sim/tb_inputs.sv) | Actual BTN connections through production synchronizers, debounce, pending events and frame updates. Reject 125,999 samples, accept 126,000, and count one pulse for a longer press. |

### Vivado waveform walkthrough

1. Create the project using the README command, open `build/project/logic_dash.xpr` and select the bench under Simulation Sources. Set it as top, then run Behavioral Simulation.
2. For startup, add `board/clk`, `board/rst`, `board/x`, `board/active`, `board/de_q` and channel zero's `encoder/active_q` before restarting. Run All. Measure the first high interval of the registered enable in pixel cycles. Repeat just after forced lock loss near the end of the bench.
3. For the portal case, select `tb_game`. Add `frame_tick`, `state`, `player_x`, `player_y`, `dut/candidate_y`, `dut/phase`, `dut/hit` and `dut/section_wrap`. Find the update with X=2044, Y=404 and candidate Y=408. At COMMIT both flags are high. After it, state remains PLAY and X=0.
4. For input latency, select `tb_inputs`. Add `btn`, `board/jump_button/count`, `board/action_press`, `board/game/action_pending`, `board/frame_tick` and signed decimal `board/velocity`. The press ends well before the jump. The pending bit bridges the interval.

### Startup fault and correction

The new first-line check failed on the reference RTL at 27,372,744 ps with 641 active samples. During reset, (0,0) satisfies the visible-area predicate. The old timing register therefore contained a valid indication before the renderer had accepted its first post-reset coordinate. Gating the registered enable with `!rst` discards that stale valid indication. The encoder now receives 640 active samples after startup and after simulated loss of lock. This does not test physical clock acquisition.

### Negative controls

Four isolated simulations each changed one behavior in a disposable copy. Each compiled and failed at the intended checker. These results measure detection of these particular faults only.

| Injected fault | First observed failure |
| --- | --- |
| Shift H sync one column right without changing width | Raster control mismatch at (656,0) |
| Disable the interior spike sample | Missing crash with X frozen at 524 |
| Remove the direct same-edge action input | Same-edge jump missed or retained |
| Disable the text overlay | Pixel (166,199) returned 121C32 instead of F3F4EC |
