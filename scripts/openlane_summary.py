#!/usr/bin/env python3
"""Summarize one OpenLane 2 run of logic_dash_core.

Usage: python3 scripts/openlane_summary.py RUN_DIR
RUN_DIR is the directory holding final/ and the numbered step folders.
Prints signoff metrics per corner and tracks the Endless synchronizer
stage-0 to stage-1 hold path through each STA report that lists it.
"""
import glob
import json
import os
import re
import sys

run = sys.argv[1]
m = json.load(open(os.path.join(run, "final", "metrics.json")))
corners = sorted({k.split("corner:")[1] for k in m if "corner:" in k})

print("corner              setup_ws   hold_ws  setup_v hold_v slew cap fanout")
for c in corners:
    g = lambda k: m.get(f"{k}__corner:{c}")
    print(f"{c:18} {g('timing__setup__ws'):9.3f} {g('timing__hold__ws'):9.3f} "
          f"{g('timing__setup_vio__count'):7} {g('timing__hold_vio__count'):6} "
          f"{g('design__max_slew_violation__count'):4} {g('design__max_cap_violation__count'):3} "
          f"{g('design__max_fanout_violation__count'):6}")

for k in ["design__die__area", "design__core__area", "design__instance__area",
          "design__instance__utilization", "design__instance__count__hold_buffer",
          "design__instance__count__setup_buffer", "design__instance__count__class:sequential_cell",
          "design__instance__count__class:antenna_cell", "clock__skew__worst_hold",
          "clock__skew__worst_setup", "route__wirelength", "route__drc_errors",
          "route__antenna_violation__count", "antenna__violating__nets", "antenna__violating__pins",
          "magic__drc_error__count", "klayout__drc_error__count", "magic__illegal_overlap__count",
          "design__xor_difference__count", "design__lvs_error__count",
          "design__disconnected_pin__count", "design__power_grid_violation__count",
          "timing__unannotated_net__count", "timing__unannotated_net_filtered__count",
          "ir__drop__worst", "power__total"]:
    print(f"{k} {m.get(k)}")

print("\nEndless synchronizer stage 0 -> stage 1, worst listed hold slack")
netlist = open(os.path.join(run, "final", "nl", "logic_dash_core.nl.v")).read()
stage1 = re.search(r"(\S+) \([^;]*?\.Q\(\\endless_button\.sync_ff\[1\] \)", netlist).group(1)
print(f"  stage-1 flop instance: {stage1}")
reports = sorted(glob.glob(os.path.join(run, "*-openroad-sta*", "**", "min.rpt"), recursive=True))
for rpt in reports:
    text = open(rpt).read()
    for block in re.split(r"\n(?=Startpoint:)", text):
        if block.startswith("Startpoint") and "endless_button.sync_ff[0]" in block \
                and re.search(rf"Endpoint: {re.escape(stage1)} ", block):
            slack = re.search(r"(-?\d+\.\d+)\s+slack", block)
            cells = sorted(set(re.findall(r"\(sky130_fd_sc_hd__(dlygate\w+|buf_\w+)\)", block)))
            print(f"  {os.path.relpath(rpt, run)}: {slack.group(1) if slack else '?'} ns, data cells {cells}")
            break

print("\nUnconstrained endpoints (post-route checks.rpt)")
for rpt in sorted(glob.glob(os.path.join(run, "*-openroad-stapostpnr", "*", "checks.rpt"))):
    hit = re.search(r"There are (\d+) unconstrained endpoints", open(rpt).read())
    print(f"  {os.path.relpath(rpt, run)}: {hit.group(1) if hit else 0}")
