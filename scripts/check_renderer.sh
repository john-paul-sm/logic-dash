#!/usr/bin/env bash
# Run from WSL with sv2v and the same local image used by synth_game.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/build/renderer-proof"
mkdir -p "$out"
# The renderer at ebcbb49 was unchanged through Phase 2. It still carries the
# retired KEYBOARD text option, so drop that override and keep its default
# (BTN labels), which is the only text the current renderer draws.
git show ebcbb49:rtl/video/dash_renderer.sv |
    sed -e 's/^module dash_renderer /module reference_renderer /' \
        -e 's/dash_text #(.KEYBOARD(KEYBOARD)) /dash_text /' > "$out/reference.sv"
sv2v rtl/game/dash_pkg.sv rtl/game/dash_level.sv rtl/video/dash_{sprite,text,renderer}.sv \
    "$out/reference.sv" sim/formal/renderer_equiv.sv > "$out/compare.v"
# Step 1 has arbitrary initial registers. Step 4 sees the first pixel
# after three rising edges. All inputs may change on every step.
docker run --rm --network none --pull never --user "$(id -u):$(id -g)" \
    -v "$out:/work" -w /work ghcr.io/efabless/openlane2:2.3.10 \
    yosys -q -l proof.log -p "
        read_verilog compare.v
        prep -top renderer_equiv -flatten
        memory_map
        opt
        sat -seq 4 -prove-skip 3 -prove mismatch 0 -verify -show-inputs
    "
echo "PASS renderer equivalence"
