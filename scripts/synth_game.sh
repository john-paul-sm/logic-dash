#!/usr/bin/env bash
# Standalone SKY130 area comparison. Run with bash in WSL2.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-game}" in
    game) top=dash_game; sources=(rtl/game/dash_level.sv rtl/game/dash_game.sv) ;;
    renderer) top=dash_renderer; sources=(rtl/video/dash_{sprite,text,renderer}.sv) ;;
    core)
        top=logic_dash_player_top
        sources=(rtl/game/dash_game.sv rtl/video/dash_{sprite,text,renderer}.sv
                 sim/player/logic_dash_player_top.sv)
        # Phase 3 has no separate level ROM. Keep the same boundary for comparison.
        if [[ -f rtl/game/dash_level.sv ]]; then sources=(rtl/game/dash_level.sv "${sources[@]}"); fi
        ;;
    *) echo "Usage: bash scripts/synth_game.sh [game|renderer|core]" >&2; exit 1 ;;
esac
out="$PWD/build/sky130-${top#dash_}"
lib="${PDK_ROOT:-$HOME/.local/share/logic-dash-eda/pdk}/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib"
if [[ ! -r "$lib" ]]; then
    echo "Missing $lib. Set PDK_ROOT to the directory containing sky130A." >&2
    exit 1
fi
mkdir -p "$out"
sv2v rtl/game/dash_pkg.sv "${sources[@]}" > "$out/${top#dash_}.v"
docker run --rm --network none --pull never --user "$(id -u):$(id -g)" \
    -v "$out:/work" -v "$lib:/cells.lib:ro" -w /work \
    ghcr.io/efabless/openlane2:2.3.10 yosys -l synthesis.log -p "
        read_verilog ${top#dash_}.v
        hierarchy -check -top $top
        synth -top $top -noabc
        check -assert
        dfflibmap -liberty /cells.lib
        abc -liberty /cells.lib
        clean
        stat -liberty /cells.lib
        write_verilog -noattr -noexpr mapped.v
    "
