#!/usr/bin/env bash
# Run from WSL with sv2v and the same local image used by synth_game.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/build/renderer-proof"
mkdir -p "$out"
# The renderer at ebcbb49 was unchanged through Phase 2.
git show ebcbb49:rtl/video/dash_renderer.sv |
    sed 's/^module dash_renderer /module reference_renderer /' > "$out/reference.sv"
sv2v rtl/game/dash_pkg.sv rtl/game/dash_level.sv rtl/video/dash_{sprite,text,renderer}.sv \
    "$out/reference.sv" sim/formal/renderer_equiv.sv > "$out/compare.v"
for keyboard in 0 1; do
    # Step 1 has arbitrary initial registers. Step 4 sees the first pixel
    # after three rising edges. All inputs may change on every step.
    docker run --rm --network none --pull never --user "$(id -u):$(id -g)" \
        -v "$out:/work" -w /work ghcr.io/efabless/openlane2:2.3.10 \
        yosys -q -l "proof-$keyboard.log" -p "
            read_verilog compare.v
            chparam -set KEYBOARD $keyboard renderer_equiv
            prep -top renderer_equiv -flatten
            memory_map
            opt
            sat -seq 4 -prove-skip 3 -prove mismatch 0 -verify -show-inputs
        "
    echo "PASS renderer equivalence KEYBOARD=$keyboard"
done
