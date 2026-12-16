# Logic Dash

A sidescrolling platformer inspired by Geometry Dash for the PYNQ-Z2 FPGA with HDMI output. You play with one button, steering a cube, a ship and a wave through a fixed Classic level or a shuffled Endless mode. Everything from the buttons to the 640×480 HDMI signal is SystemVerilog running in the FPGA fabric. It doesn't use the board's ARM processor or any IP cores.

**Where it stands:** The FPGA build meets timing, and the game passes my simulation tests. I still need to check HDMI and the buttons on the board. I also took the game from SystemVerilog through place and route on SKY130. The part I found most interesting was seeing [what happened to a failing hold path after clock tree synthesis](docs/sky130.md#following-one-short-path). The [routed core](docs/sky130.md) passed timing, slew, capacitance and fanout checks at all nine extracted corners, using placeholder I/O timing because it isn't connected to pads yet. It's a hard block, not a full chip.

## Building and testing it

I'm using Vivado 2026.1. From the root of this repo, run the following in a terminal with Vivado on your PATH.

```sh
vivado -mode batch -source scripts/build.tcl
```

Open Hardware Manager in Vivado, connect to the board and program it with `build/logic_dash.bit`. If you'd rather open the project in Vivado, add `-tclargs project` to the command above and open `build/project/logic_dash.xpr`.

These tests check gameplay, frame updates, the level ROM and video output in simulation.

```sh
vivado -mode batch -source scripts/test.tcl -tclargs tb_level tb_game tb_frame_commit tb_video tb_board frames trace
```

After that, run `.\scripts\check_frames.ps1 -Trace` in PowerShell to compare the six images and all 15,829 game updates against the earlier versions.

If you also want to simulate the buttons with the same debounce time I'm using on the board, run `vivado -mode batch -source scripts/test.tcl`. Just a heads up, that test has taken between 11 and 18 minutes on my laptop to simulate a little under 50 ms of gameplay. I put the [test results and how to look at the waveforms in Vivado](docs/baseline.md) in a separate file.

## How to play

Plug your monitor into **HDMI OUT** on the PYNQ-Z2 (there are two HDMI ports on the board).

| Button | What it does |
| --- | --- |
| BTN0 | Jump or fly |
| BTN1 | Start or restart Classic |
| BTN2 | Start or restart Endless |

Classic goes from cube to ship to wave. In Endless, you get all three in a shuffled order and the game keeps going until you crash.

# Why I made it

I was inspired to create this project after seeing other people get games such as Pong, Flappy Bird, and Clue running on their FPGAs. Since I also love video games, I wanted to give it a try. I used to play Geometry Dash a lot when I was much younger (and I'm still pretty tapped in with the game news), so I figured it'd be a pretty straightforward game to implement since you only need one button to play.

One thing I didn't think about at first was what happens if you press and release the button in between two frames. By the time the game checks if you're holding the button, you've already let go of it. So for the cube, I have to keep track of whether you pressed the button at any point since the last frame. For the ship and wave, I actually do want to know if you're still holding it down.

I also wanted to take on the challenge of learning how to get video out through HDMI for a few reasons.

1. The PYNQ-Z2 has HDMI built in.
2. I'm off campus at the time of writing this and don't have access to a monitor that supports VGA.
3. I really don't want to spend money on an HDMI to VGA cable.

# Two decisions I measured

## Sharing the level ROM between the screen and the collision checks

The game only moves once per frame, but I was checking three places on the level at the same time, using separate copies of the level logic. I ended up storing the level in block RAM and letting the game borrow it from the renderer for three reads while the screen is blank. The collision check now takes five extra clock cycles, about 198 ns, and the vertical blanking interval it has to fit in lasts 36,000 cycles. The game still updates once per frame, and a press that arrives during the check counts toward the next frame.

On the FPGA, that took the LUT count from 1,940 to 1,101 (−43%), at the cost of 36 more flip-flops and one RAMB18. Setup slack went from 20.96 to 27.70 ns. Those are the before and after builds for this one change. Later changes moved the totals again, so the current build numbers are further down. I wrote up [how the collision checks work, how I checked them against the old version and what changed on SKY130](docs/level-engine.md).

## Getting the SKY130 layout through its electrical checks

My first layout that passed timing at all nine corners still had transitions up to 0.958 ns against the 0.75 ns target in my SDC, and eight buffers driving more than ten loads. It met the library's looser 1.5 ns limit, so I hadn't been treating those as failures. I made those targets pass/fail in my audit script and changed only OpenLane's repair settings.

- Capping repair wire lengths (100 µm for data, 60 µm for the clock tree) and adding slew margin during global routing cleared the fanout violations and most of the slew failures. Every trial that cleared fanout then failed hold by 0.028 to 0.069 ns at the fast corner, all on paths from the reset input.
- I made reset arrive 0.15 ns early in a copy of the SDC that only the repair steps read. The final timing check still uses the original SDC, and hold passed at all nine corners.
- One net still reached 0.7536 ns because the layout steps had swapped its driver for a weaker version of the same cell. Excluding the weaker cell kept the stronger driver. The worst transition is now 0.622 ns.

All of that cost 7.6% more area and 5.0% more estimated power than the first passing layout. Setup slack is still above 21 ns in a 39.69 ns clock period. Running `scripts/openlane_summary.py` with `--require-electrical` passes this layout and rejects the first passing layout and the wire-limited one. The [full write-up](docs/sky130.md) covers what this doesn't include yet: real I/O timing, pads, the TMDS serializer (the core stops at three parallel 10-bit symbols) and a supply plan.

# Other things I changed

For the wave, I only save a point every four pixels and use the direction the wave was going in to fill in the other three. I started with a 640-bit trail. Just by changing how I wrote to that array, Vivado was able to use distributed RAM and the flip-flop count for the whole design went from 901 to 259. I later got the trail down to 328 bits by looking at how many points you can actually see on screen.

When I first switched to a single write port, the flip-flop count on SKY130 stayed exactly the same. Shrinking the array later saved 306 flip-flops across the core, including the cost of the new pointer. I went into a little more detail about [why that happened and how I tested it](docs/wave-history.md).

I also split the renderer into three stages. It takes two more clock cycles for a pixel to show up, but once the pipeline fills up I still get a pixel every clock cycle. I put together a [comparison of both renderers](docs/renderer.md), including how I checked that the game still looks and plays the same.

The [portable core](rtl/core/logic_dash_core.sv) handles everything from the buttons to the three 10-bit TMDS symbols. The [PYNQ-Z2 wrapper](rtl/board/pynq_z2_top.sv) takes care of clock generation, reset release and serialization. The current FPGA build uses 1,163 LUTs, 432 registers, one RAMB18 and zero DSPs, with 26.6 ns of setup slack.

Enjoy! Feedback on this project is appreciated. I will create a more thorough write-up on this project soon on my website.
