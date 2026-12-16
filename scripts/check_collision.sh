#!/usr/bin/env bash
# Bounded equivalence of the ROM scheduler and Phase 3 collision predicate.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/build/collision-proof"
mkdir -p "$out"
sv2v rtl/game/dash_{pkg,level,game}.sv > "$out/game.v"
sv2v rtl/game/dash_pkg.sv sim/formal/collision_equiv.sv > "$out/compare.v"
# Step 1 starts idle and takes one tick. By step 6 all three registered
# responses have been consumed, and the commit edge has not yet occurred.
docker run --rm --network none --pull never --user "$(id -u):$(id -g)" \
    -v "$out:/work" -w /work ghcr.io/efabless/openlane2:2.3.10 \
    yosys -q -l proof.log -p '
        read_verilog game.v
        proc
        expose dash_game/w:hit dash_game/w:candidate_y
        read_verilog compare.v
        prep -top collision_equiv -flatten
        memory_map
        opt
        check -assert
        sat -seq 6 -set-at 1 busy 0 -set frame_tick 0 -set-at 1 frame_tick 1 -prove-skip 5 -prove busy 1 -prove mismatch 0 -verify -show-inputs
    '
echo "PASS collision equivalence"
