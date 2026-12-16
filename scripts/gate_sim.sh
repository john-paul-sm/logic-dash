#!/usr/bin/env bash
# Zero-delay four-state gate-level comparison of a routed logic_dash_core
# netlist against the RTL that OpenLane synthesized, with Icarus Verilog and the
# SKY130 HD functional cell models (FUNCTIONAL, UNIT_DELAY empty, no
# USE_POWER_PINS: the logical netlist has no supply pins and the models tie
# their supplies internally).
# Usage (WSL bash): bash scripts/gate_sim.sh NETLIST RTL_V OUT_DIR [plusargs...]
#   NETLIST  routed logical netlist, e.g. <run>/final/nl/logic_dash_core.nl.v
#   RTL_V    sv2v output that OpenLane read, e.g. <work>/src/logic_dash_core.v
# Compiles into a fresh OUT_DIR and runs the default comparison; extra arguments
# are passed to the simulation as plusargs (see sim/gate/tb_gate_tmds.v).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
netlist=$(realpath "${1:?Usage: gate_sim.sh NETLIST RTL_V OUT_DIR [plusargs]}")
rtl=$(realpath "${2:?RTL_V}")
out=${3:?OUT_DIR}; shift 3
pdk=${PDK_ROOT:-$HOME/.local/share/logic-dash-eda/pdk}
models=$pdk/sky130A/libs.ref/sky130_fd_sc_hd/verilog
declare -A used=()
for arg in "$@"; do
    key=${arg%%=*}
    if [[ ! $arg =~ ^\+(CYCLES|RESET_CYCLES|INJECT|INJECT_BIT|PRESS2?_(BTN|AT|LEN))=[0-9]{1,9}$ &&
          $arg != +INJECT_X && ! $arg =~ ^\+VCD=[a-zA-Z0-9_.-]{1,120}\.vcd$ ]]; then
        echo "Invalid plusarg: $arg" >&2; exit 2
    fi
    if [[ -v used[$key] ]]; then echo "Duplicate plusarg: $key" >&2; exit 2; fi
    used[$key]=1
done
mkdir -p "$(dirname "$out")"
mkdir "$out"
out=$(realpath "$out")

# The netlist and the RTL both define module logic_dash_core. Rename the RTL top.
grep -c '^module logic_dash_core (' "$rtl" | grep -qx 1
sed 's/^module logic_dash_core (/module logic_dash_core_rtl (/' "$rtl" > "$out/rtl_renamed.v"
{
    sha256sum "$netlist" "$rtl" "$here/sim/gate/tb_gate_tmds.v" "$models/primitives.v" "$models/sky130_fd_sc_hd.v"
    (cd "$out" && sha256sum rtl_renamed.v)
    iverilog -V 2>&1 | sed -n '1p'
} > "$out/inputs.txt"

iverilog -g2012 -DFUNCTIONAL -DUNIT_DELAY= -o "$out/sim.vvp" -s tb_gate_tmds \
        "$here/sim/gate/tb_gate_tmds.v" "$out/rtl_renamed.v" \
        "$models/primitives.v" "$models/sky130_fd_sc_hd.v" "$netlist" \
        > "$out/compile.log" 2>&1 || { cat "$out/compile.log"; exit 1; }
cd "$out"
vvp -N sim.vvp "$@" 2>&1 | tee sim.log
grep -qx 'GATE-LEVEL PASS: 0 mismatches, 0 unknowns' sim.log
if grep -Eq '^(GATE-LEVEL FAIL|MISMATCH|RTL UNKNOWN|ERROR|FATAL)' sim.log; then exit 1; fi
