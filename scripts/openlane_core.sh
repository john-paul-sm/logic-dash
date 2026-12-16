#!/usr/bin/env bash
# SKY130A HD physical implementation of logic_dash_core with OpenLane 2 (Classic
# flow). Run with bash in WSL2 from anywhere: bash scripts/openlane_core.sh TAG
# Each run uses a new work directory on the WSL filesystem. Copy it into build/
# afterwards for evidence. Signoff STA reads the checkout SDC unchanged. PnR
# repair reads repair.sdc, the same SDC with the rst input made 0.15 ns earlier,
# so hold repair leaves margin on the reset input.
set -euo pipefail
cd "$(dirname "$0")/.."
tag=${1:?Usage: bash scripts/openlane_core.sh RUN_TAG}
[[ $tag =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "Invalid run tag: $tag" >&2; exit 1; }
image=ghcr.io/efabless/openlane2:2.3.10
pdkroot=${PDK_ROOT:-$HOME/.local/share/logic-dash-eda/pdk}
work=${OPENLANE_WORK:-$HOME/.local/share/logic-dash-eda/runs}/$tag
[[ -e $work ]] && { echo "$work already exists. Use a new tag." >&2; exit 1; }
[[ -d $pdkroot/sky130A ]] || { echo "Missing $pdkroot/sky130A" >&2; exit 1; }

sources=(rtl/game/dash_pkg.sv rtl/game/dash_level.sv rtl/game/dash_game.sv
         rtl/video/dash_{sprite,text,renderer}.sv rtl/video/{video_timing,tmds_encoder}.sv
         rtl/core/{button_filter,logic_dash_core}.sv)
mkdir -p "$work/src"
sv2v "${sources[@]}" > "$work/src/logic_dash_core.v"
cp constraints/sky130_core.sdc "$work/src/sky130_core.sdc"
cp "$work/src/sky130_core.sdc" "$work/src/repair.sdc"
echo 'set_input_delay -min -0.15 -clock clk [get_ports rst]' >> "$work/src/repair.sdc"
cp openlane/config.json "$work/config.json"
{
    sha256sum "${sources[@]}" constraints/sky130_core.sdc openlane/config.json scripts/openlane_core.sh
    (cd "$work" && sha256sum src/repair.sdc src/logic_dash_core.v src/sky130_core.sdc config.json)
} > "$work/inputs.sha256"
{
    echo "sv2v $(sv2v --numeric-version)"
    echo "image $image $(docker image inspect --format '{{.Id}}' "$image")"
    echo "open_pdks $(awk '/open_pdks/ {print $2}' "$pdkroot/sky130A/SOURCES")"
} > "$work/tools.txt"

echo "Work directory: $work"
docker run --rm --network none --pull never --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$work:/design" -v "$pdkroot:/pdk:ro" -w /design "$image" \
    openlane --manual-pdk --pdk-root /pdk --run-tag "$tag" config.json \
    2>&1 | tee "$work/openlane-console.txt"
exit "${PIPESTATUS[0]}"
