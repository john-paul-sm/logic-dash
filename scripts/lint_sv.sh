#!/usr/bin/env bash
# Verilator lint of the original SystemVerilog core sources with the flags
# OpenLane 2.3.10 used on the sv2v output (01-verilator-lint), so warnings point
# at SV file:line. Uses the Verilator inside the OpenLane image.
# Usage (WSL bash, repo root or a verified copy): bash scripts/lint_sv.sh OUT_LOG
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(realpath -m "${1:?Usage: lint_sv.sh OUT_LOG}")
image=ghcr.io/efabless/openlane2:2.3.10
sources=(rtl/game/dash_pkg.sv rtl/game/dash_level.sv rtl/game/dash_game.sv
         rtl/video/dash_{sprite,text,renderer}.sv rtl/video/{video_timing,tmds_encoder}.sv
         rtl/core/{button_filter,logic_dash_core}.sv)
{
    sha256sum "${sources[@]}"
    docker run --rm --network none --pull never --user "$(id -u):$(id -g)" -e HOME=/tmp \
        -v "$PWD:/src:ro" -w /src "$image" \
        sh -c "verilator --version; verilator --lint-only --Wall --Wno-DECLFILENAME --Wno-EOFNEWLINE \
               --Wno-fatal --top-module logic_dash_core ${sources[*]} 2>&1; echo verilator exit \$?"
} > "$out" 2>&1
grep -c '^%Warning-' "$out" || true
