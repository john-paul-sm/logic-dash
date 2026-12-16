#!/usr/bin/env bash
# Icarus 12, Run 5 OpenSTA SDF, cell propagation only. No interconnect,
# setup/hold, pulse-width checks or notifier modelling. This is a startup
# smoke test. A functional comparison alone cannot establish annotation.
# WSL: bash scripts/gate_sim_sdf.sh NETLIST RTL_V SDF OUT_DIR
set -euo pipefail
[[ $# == 4 ]] || { echo 'Expected NETLIST RTL_V SDF OUT_DIR' >&2; exit 2; }
netlist=$(realpath "$1")
rtl=$(realpath "$2")
sdf=$(realpath "$3")
tb=$(realpath "$(dirname "$0")/../sim/gate/tb_gate_tmds.v")
models=${PDK_ROOT:-$HOME/.local/share/logic-dash-eda/pdk}/sky130A/libs.ref/sky130_fd_sc_hd/verilog
models=$(realpath "$models")
mkdir "$4"
cd "$4"
sha256sum "$netlist" "$rtl" "$sdf" "$tb" "$models/"{primitives,sky130_fd_sc_hd}.v > inputs.sha256
iverilog -V > version.log 2>&1
grep -c '^module logic_dash_core (' "$rtl" | grep -qx 1
sed 's/^module logic_dash_core (/module logic_dash_core_rtl (/' "$rtl" > rtl.v

# Icarus leaves delayed setuphold arguments undriven. Feed only the three
# DFF variants' functional inputs directly. Their specify CLK-to-Q arcs stay.
sed -E '/^module sky130_fd_sc_hd__dfxtp_[124] /,/^endmodule/ {
    s/wire D_delayed  ;/wire D_delayed = D;/
    s/wire CLK_delayed;/wire CLK_delayed = CLK;/
}' "$models/sky130_fd_sc_hd.v" > timing.v
for pin in D CLK; do
    grep -c "wire ${pin}_delayed = ${pin};" timing.v | grep -qx 6
done
# The unused power bleeder has an invalid VPWR reference in its timing view.
if grep -q 'sky130_fd_sc_hd__lpflow_bleeder_1' "$netlist"; then exit 1; fi

# Keep only cell delays. The first CELL is the top-level interconnect.
grep -qm1 '(CELLTYPE "logic_dash_core")' "$sdf"
awk '/^ \(CELL$/ { ++cells }
     cells == 1 {next}
     /^  \(TIMINGCHECK/ {skip=1}
     skip {if (/^  \)$/) skip=0; next}
     { print }' "$sdf" > core.sdf
if grep -Eq 'INTERCONNECT|TIMINGCHECK' core.sdf; then exit 1; fi
grep 'IOPATH' "$sdf" > original.paths
grep 'IOPATH' core.sdf | cmp original.paths -
echo "Cell IOPATH records offered: $(wc -l < original.paths)"
sha256sum core.sdf rtl.v timing.v > prepared.sha256
iverilog -g2012 -gspecify -DGATE_SDF -DUNIT_DELAY= -DSKY130_FD_SC_HD__LPFLOW_BLEEDER_1_V \
    -s tb_gate_tmds -o test.vvp "$tb" rtl.v "$models/primitives.v" timing.v "$netlist" > compile.log 2>&1
vvp -N test.vvp -sdf-warn +VCD=out.vcd +CYCLES=801 2>&1 | tee timed.log
if grep -Ei 'sdf (error|warning)|fatal|mismatch cycle' timed.log; then exit 1; fi
grep -qx 'GATE-LEVEL PASS: 0 mismatches, 0 unknowns' timed.log
