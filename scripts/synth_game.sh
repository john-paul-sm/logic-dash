#!/usr/bin/env bash
# Standalone SKY130 area comparison for dash_game. Run with bash in WSL2.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/build/sky130-game"
lib="${PDK_ROOT:-$HOME/.local/share/logic-dash-eda/pdk}/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib"
if [[ ! -r "$lib" ]]; then
    echo "Missing $lib. Set PDK_ROOT to the directory containing sky130A." >&2
    exit 1
fi
mkdir -p "$out"
sv2v rtl/game/dash_pkg.sv rtl/game/dash_game.sv > "$out/game.v"
docker run --rm --network none --pull never --user "$(id -u):$(id -g)" \
    -v "$out:/work" -v "$lib:/cells.lib:ro" -w /work \
    ghcr.io/efabless/openlane2:2.3.10 yosys -l synthesis.log -p '
        read_verilog game.v
        hierarchy -check -top dash_game
        synth -top dash_game -noabc
        check -assert
        dfflibmap -liberty /cells.lib
        abc -liberty /cells.lib
        clean
        stat -liberty /cells.lib
        write_verilog -noattr -noexpr mapped.v
    '
