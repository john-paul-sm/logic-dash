# fpg(ad)

A one-button SystemVerilog side-scroller for the PYNQ-Z2. One clean run takes 1,800 frames, about 30 seconds. Jump over single and double spikes, fly through alternating gates, then steer the wave through the final corridor and cross the checkered line.

## Play on the board

1. Power the PYNQ-Z2, connect its PROG/UART micro-USB port to the Vivado computer, and connect **HDMI OUT** to a monitor that accepts 640×480 video at 60 Hz.
2. In Vivado **Hardware Manager**, select **Open Target → Auto Connect**, select the XC7Z020, then **Program Device**. Use `build/fpg(ad).bit`. The title screen appears after the video clock locks.
3. Press **BTN1** to start. Pressing it during play starts a fresh attempt. The crash and finish screens wait for a new BTN1 press.

| Section | BTN0 | Course |
| --- | --- | --- |
| Cube | Tap to jump. Hold to jump again on landing. | Clear the coral spikes. The cube rotates while airborne. |
| Ship | Hold to accelerate up. Release to accelerate down. | Anticipate each gate. The ship pitches with its vertical speed. |
| Wave | Hold for a 45° climb. Release for a 45° dive. | Reverse before reaching the walls. Your zigzag remains visible until it scrolls offscreen. |

Violet portals switch modes and place the player in the middle of the next section. The HUD shows the current mode and progress to the finish.

## Build and simulate

Use a Vivado environment with Zynq-7000 device support. Run the tests and build from the repository root in a Vivado command prompt.

```sh
vivado -mode batch -source scripts/test.tcl
vivado -mode batch -source scripts/build.tcl
```

The build targets `xc7z020clg400-1`. It runs synthesis, placement, routing, static timing analysis and design-rule checks before writing the bitstream. Read `build/timing.rpt`, `build/utilization.rpt` and `build/drc.rpt` for the results.

In Vivado, choose **File → Open Project**, browse to `fpga-gd/build/project/`, and select `fpgad.xpr`. Vivado project filenames use `fpgad` because Vivado rejects parentheses in project names. The game displays `fpg(ad)` on the title screen.

On a fresh checkout, generate the project with the following command. The project references the RTL in this tree and selects `tb_game` for behavioral simulation.

```sh
vivado -mode batch -source scripts/build.tcl -tclargs project
```

## Test without a monitor

Run this command from the repository root in a Vivado command prompt. XSim supplies the button presses, plays through all three modes, and captures the renderer output. You can run it with the FPGA disconnected.

```sh
vivado -mode batch -source scripts/test.tcl -tclargs frames
```

Open `ready.ppm`, `cube.ppm`, `ship.ppm`, `wave.ppm`, `crash.ppm`, and `finish.ppm` in `build/sim/` with a PPM-capable image viewer. The `tb_game.log`, `tb_video.log`, and `tb_board.log` files in the same folder each contain a `PASS` line on success.

For waveforms, open the generated Vivado project, select **Run Simulation → Run Behavioral Simulation**, and add `state`, `mode`, `player_x`, `player_y`, and `action_held` from `tb_game` to the Wave window. Choose **Restart** and **Run All** to see the complete attempt sequence. Physical BTN0 and BTN1 control the game when the bitstream is running on the board.

## Source layout

| Path | Responsibility |
| --- | --- |
| `rtl/game/dash_pkg.sv` | Shared types, dimensions, portal positions and handcrafted terrain |
| `rtl/game/dash_game.sv` | Frame-stepped state machine, fixed-point motion, collision and wave history |
| `rtl/video/` | Raster timing, sprites, bitmap type, scene composition and TMDS encoding |
| `rtl/board/` | PYNQ-Z2 top level, button conditioning, 7-series clocks and output serializers |
| `constraints/pynq_z2.xdc` | Clock, pin assignments, I/O standards and asynchronous button timing |
| `sim/` | Self-checking SystemVerilog testbenches |
| `scripts/` | Vivado build, project generation and XSim test entry points |
| `build/` | Generated bitstream, reports, simulations and optional GUI project |

## RTL design

The game and renderer share a pixel clock. A one-cycle enable at the start of vertical blanking advances gameplay, keeping the visible scene stable for the whole frame. Each button passes through two synchronizer stages and approximately 5 ms of debounce. The game retains a press that falls between frame updates.

World X advances four pixels per frame. Motion uses signed quarter-pixel units. Collision checks the next position against the same terrain function used to draw each column, including spike peaks inside the player's inset hitbox. The wave records one height and direction every four pixels in a 64-entry ring. The renderer interpolates the three intervening pixels and displays only history belonging to the current run.

The board wrapper generates a 25.1953125 MHz pixel clock and a phase-related 125.9765625 MHz serializer clock. An 800×525 total raster produces 59.989 Hz refresh. Three encoders generate DVI-compatible TMDS video over HDMI, with sync on the blue channel. Output serializers shift ten bits per pixel, least significant bit first. A fourth lane forwards the pixel clock.

## Verification and board notes

- `tb_game` plays the whole course through its control inputs and checks auto-jump, rotation, both portals, ship acceleration, every visible wave-history sample, and restart from both terminal screens.
- `tb_video` checks raster counts across a full frame, blanking codes, pixel encode/decode and bounded TMDS running disparity.
- `tb_board` tests contact bounce and decodes two scanlines at the top-level differential pads using the Xilinx clock and serializer simulation models.
- The game runs in programmable logic. Vivado can report **ZPS7-1** for this PL-only design. The routed timing report lists the asynchronous buttons and dedicated serialized outputs without external input/output delay budgets.
- If the bitstream programs but the monitor reports no signal, check **HDMI OUT** and the monitor's 640×480 input support. The 125 MHz PL reference comes from the Ethernet PHY and stops while the PHY is held in reset. If other software changed the PHY state, boot the normal PYNQ image to initialize the board, then program the game again through Hardware Manager. See sections 5, 13 and 14 of the [TUL PYNQ-Z2 reference manual](https://dpoauwgwqsy2x.cloudfront.net/Download/PYNQ_Z2_User_Manual_v1.1.pdf).
