#!/usr/bin/env bash
# Standalone SKY130 synthesis. Run with bash in WSL2.
#   game      dash_game with its level ROM
#   renderer  dash_renderer with sprite and text
#   core      logic_dash_core, then post-synthesis STA at three corners
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-game}" in
    game) top=dash_game; sources=(rtl/game/dash_level.sv rtl/game/dash_game.sv) ;;
    renderer) top=dash_renderer; sources=(rtl/video/dash_{sprite,text,renderer}.sv) ;;
    core)
        top=logic_dash_core
        sources=(rtl/game/dash_level.sv rtl/game/dash_game.sv
                 rtl/video/dash_{sprite,text,renderer}.sv rtl/video/{video_timing,tmds_encoder}.sv
                 rtl/core/{button_filter,logic_dash_core}.sv)
        ;;
    *) echo "Usage: bash scripts/synth_game.sh [game|renderer|core]" >&2; exit 1 ;;
esac
pdk="${PDK_ROOT:-$HOME/.local/share/logic-dash-eda/pdk}/sky130A"
libdir="$pdk/libs.ref/sky130_fd_sc_hd/lib"
rules="$pdk/libs.tech/openlane/sky130_fd_sc_hd"
lib="$libdir/sky130_fd_sc_hd__tt_025C_1v80.lib"
if [[ ! -r "$lib" ]]; then
    echo "Missing $lib. Set PDK_ROOT to the directory containing sky130A." >&2
    exit 1
fi
mkdir -p build
out=$(mktemp -d "$PWD/build/sky130-${top#dash_}-XXXXXXXX")
echo "Results: $out"
# Use the same library restrictions for sequential and combinational logic.
lists=("$rules/no_synth.cells" "$rules/drc_exclude.cells")
sha256sum "$lib" "${lists[@]}" > "$out/pdk.sha256"
LC_ALL=C sort -u "${lists[@]}" > "$out/excluded.cells"
exclude=
reject='t:sky130_fd_sc_hd__lpflow_*'
while read -r cell; do
    [[ $cell =~ ^sky130_fd_sc_hd__[A-Za-z0-9_]+$ ]] || { echo "Invalid cell: $cell" >&2; exit 1; }
    exclude+=" -dont_use $cell"
    reject+=" t:$cell"
done < "$out/excluded.cells"
grep -q '^sky130_fd_sc_hd__lpflow_' "$out/excluded.cells"
sv2v rtl/game/dash_pkg.sv "${sources[@]}" > "$out/${top#dash_}.v"
docker run --rm --network none --pull never --user "$(id -u):$(id -g)" \
    -v "$out:/work" -v "$lib:/cells.lib:ro" -w /work \
    ghcr.io/efabless/openlane2:2.3.10 yosys -l synthesis.log -p "
        read_verilog ${top#dash_}.v
        hierarchy -check -top $top
        synth -top $top -noabc
        check -assert
        dfflibmap -liberty /cells.lib $exclude
        abc -liberty /cells.lib $exclude
        clean
        select -assert-none $reject
        stat -liberty /cells.lib
        write_verilog -noattr -noexpr mapped.v
    "
echo "PASS cell exclusions"
[[ $top == logic_dash_core ]] || exit 0

# Post-synthesis STA with ideal clocks and no wire load. It checks the SDC
# and the logic depth only. Placement, routing and clock tree come later.
cp constraints/sky130_core.sdc "$out/core.sdc"
status=0
for corner in tt_025C_1v80 ss_100C_1v60 ff_n40C_1v95; do
    cat > "$out/sta-$corner.tcl" <<EOF
read_liberty /libs/sky130_fd_sc_hd__$corner.lib
read_verilog mapped.v
link_design $top
read_sdc core.sdc
check_setup -verbose
report_checks -path_delay max -format full_clock_expanded -fields {slew cap fanout} -digits 3
report_checks -path_delay min -format full_clock_expanded -digits 3
report_worst_slack -max -digits 6
report_worst_slack -min -digits 6
puts "Setup TNS"
report_tns -digits 6
report_check_types -max_slew -max_capacitance -violators -digits 3
EOF
    docker run --rm --network none --pull never --user "$(id -u):$(id -g)" \
        -v "$out:/work" -v "$libdir:/libs:ro" -w /work \
        ghcr.io/efabless/openlane2:2.3.10 sta -no_splash -exit "sta-$corner.tcl" > "$out/sta-$corner.log" 2>&1
    # This OpenSTA release prints identical prefixes for max and min.
    awk -v corner="$corner" '
        /^Error:/ { bad=1 }
        /^worst slack / {
            n++
            if ($3 !~ /^[0-9]+[.][0-9]+$/) bad=1
            print corner, (n==1 ? "setup" : "hold"), $3, "ns"
        }
        END { exit (bad || n!=2) }
    ' "$out/sta-$corner.log" || status=1
done
if (( status )); then echo "FAIL timing or incomplete STA reports in $out" >&2; fi
exit "$status"
