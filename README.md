# Logic Dash

A sidescrolling platformer inspired by Geometry Dash for the PYNQ-Z2 FPGA with HDMI output.

I also took the game from SystemVerilog through place and route on SKY130. The part I found most interesting was seeing [what happened to a failing hold path after clock tree synthesis](docs/sky130.md). The [routed core](docs/sky130.md) passed timing, slew, capacitance and fanout checks at all nine extracted corners, using placeholder I/O timing because it isn't connected to pads yet. The FPGA build generates a bitstream. I still need to check HDMI and the buttons on the board.

I was inspired to create this project after seeing other people get games such as Pong, Flappy Bird, and Clue running on their FPGAs. Since I also love video games, I wanted to give it a try. I used to play Geometry Dash a lot when I was much younger (and I'm still pretty tapped in with the game news), so I figured it'd be a pretty straightforward game to implement since you only need one button to play.

One thing I didn't think about at first was what happens if you press and release the button in between two frames. By the time the game checks if you're holding the button, you've already let go of it. So for the cube, I have to keep track of whether you pressed the button at any point since the last frame. For the ship and wave, I actually do want to know if you're still holding it down.

I also wanted to take on the challenge of learning how to get video out through HDMI for a few reasons.

1. The PYNQ-Z2 has HDMI built in.
2. I'm off campus at the time of writing this and don't have access to a monitor that supports VGA.
3. I really don't want to spend money on an HDMI to VGA cable.

# How to play

Plug your monitor into **HDMI OUT** on the PYNQ-Z2 (there are two HDMI ports on the board).

| Button | What it does |
| --- | --- |
| BTN0 | Jump or fly |
| BTN1 | Start or restart Classic |
| BTN2 | Start or restart Endless |

Classic goes from cube to ship to wave. In Endless, you get all three in a shuffled order and the game keeps going until you crash.

## Running it on the board

I'm using Vivado 2026.1. From the root of this repo, run the following in a terminal with Vivado on your PATH.

```sh
vivado -mode batch -source scripts/build.tcl
```

Open Hardware Manager in Vivado, connect to the board and program it with `build/logic_dash.bit`. If you'd rather open the project in Vivado, add `-tclargs project` to the command above and open `build/project/logic_dash.xpr`.

# Testing

I use these tests to check gameplay, frame updates, the level ROM and video output in simulation.

```sh
vivado -mode batch -source scripts/test.tcl -tclargs tb_level tb_game tb_frame_commit tb_video tb_board frames trace
```

After that, run `.\scripts\check_frames.ps1 -Trace` in PowerShell to compare the six images and all 15,829 game updates against the earlier versions.

If you also want to simulate the buttons with the same debounce time I'm using on the board, run `vivado -mode batch -source scripts/test.tcl`. Just a heads up, that last test took almost 17 minutes to simulate a little under 50 ms of gameplay. I put the [test results and how to look at the waveforms in Vivado](docs/baseline.md) in a separate file.

# What I changed

For the wave, I only save a point every four pixels and use the direction the wave was going in to fill in the other three. I started with a 640-bit trail. Just by changing how I wrote to that array, Vivado was able to use distributed RAM and the flip-flop count for the whole design went from 901 to 259. I later got the trail down to 328 bits by looking at how many points you can actually see on screen.

When I first switched to a single write port, the flip-flop count on SKY130 stayed exactly the same. Shrinking the array later saved 306 flip-flops across the core, including the cost of the new pointer. I went into a little more detail about [why that happened and how I tested it](docs/wave-history.md).

I also split the renderer into three stages. It takes two more clock cycles for a pixel to show up, but once the pipeline fills up I still get a pixel every clock cycle. I put together a [comparison of both renderers](docs/renderer.md), including how I checked that the game still looks and plays the same.

The next thing I wanted to figure out was why I was checking three places on the level at the same time when the game only moves once per frame. I ended up storing the level in block RAM and letting the game borrow it from the renderer for three reads while the screen is blank. That took the LUT count from 1,940 to 1,101. I wrote up [how the collision checks work and what changed on SKY130](docs/level-engine.md).

The [portable core](rtl/core/logic_dash_core.sv) handles everything from the buttons to the three 10-bit TMDS symbols. The [PYNQ-Z2 wrapper](rtl/board/pynq_z2_top.sv) takes care of clock generation, reset release and serialization. The latest routed FPGA build uses 1,163 LUTs, 432 registers, one RAMB18 and zero DSPs.

Enjoy! Feedback on this project is appreciated. I will create a more thorough write-up on this project soon on my website.
