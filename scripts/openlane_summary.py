#!/usr/bin/env python3
"""Audit one OpenLane 2 run of logic_dash_core.

Usage: python3 scripts/openlane_summary.py RUN_DIR [--sta-dir DIR [--run-sta]] [--require-electrical]

RUN_DIR holds final/ and the numbered step folders. The audit never treats a
missing, empty or unparsable report as zero. It requires the nine extracted
corners, cross-checks metrics.json against the raw per-corner reports, reports
power by corner, checks that the only unconstrained endpoints are the three
button synchronizer inputs found by netlist connectivity, and follows the
Endless synchronizer stage-0 to stage-1 path. When --sta-dir is given, that
path is also timed directly in every corner with OpenSTA, using the routed
netlist, the matching SPEF, the signoff SDC and a propagated clock (--run-sta
runs OpenSTA in the OpenLane image into a new directory; without it, existing
logs are verified against the original inputs, including the local PDK). New
targeted runs also report each corner's worst slew, capacitance and fanout
margin and the worst hold path from the rst input. The audit confirms from each
corner's sta.log that post-route STA read resolved.json's SIGNOFF_SDC_FILE.
--require-electrical fails on any extracted slew, capacitance or fanout
violation and requires the signoff SDC to set max transition and max fanout.

Exit status: 0 all evidence present and all gates pass, 1 a gate failed or an
unexpected result appeared, 2 evidence was missing or malformed.
"""
import argparse
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys

CORNERS = [f"{rc}_{pvt}" for rc in ("min", "nom", "max")
           for pvt in ("tt_025C_1v80", "ss_100C_1v60", "ff_n40C_1v95")]
ASYNC_PORTS = {"btn[0]": "jump_button", "btn[1]": "start_button", "btn[2]": "endless_button"}
SYNC_OWNER = "endless_button"
OUTPUT_PINS = {"X", "Y", "Q", "Q_N", "HI", "LO"}
# Single-input, non-inverting cells that hold repair or buffering may insert.
PASS_CELL = re.compile(r"sky130_fd_sc_hd__(buf|clkbuf|dlygate|dlymetal|clkdlybuf)\w*$")
FLOP = re.compile(r"sky130_fd_sc_hd__dfxtp_\d+$")
DIODE = re.compile(r"sky130_fd_sc_hd__diode_\d+$")
STA_POST = None  # the single <N>-openroad-stapostpnr step; its number depends on the flow config
IMAGE = "ghcr.io/efabless/openlane2:2.3.10"
TOL = 6e-5  # summary.rpt prints four decimals


class Audit:
    def __init__(self, run):
        self.run = run
        self.missing, self.failed = [], []

    def miss(self, what):
        self.missing.append(what)
        print(f"  !! MISSING/MALFORMED: {what}")

    def fail(self, what):
        self.failed.append(what)
        print(f"  !! FAIL: {what}")

    def path(self, *parts):
        return os.path.join(self.run, *parts)

    def text(self, *parts):
        p = self.path(*parts)
        if not os.path.isfile(p):
            self.miss(f"{os.path.join(*parts)} does not exist")
            return None
        t = open(p, encoding="utf-8", errors="replace").read()
        if not t.strip():
            self.miss(f"{os.path.join(*parts)} is empty")
            return None
        return t


def section(text, header):
    """Body of the report section whose title starts with header, or None.
    OpenROAD reports frame each title with lines made only of '='."""
    parts = re.split(r"^=+\n", text, flags=re.M)
    for title, body in zip(parts, parts[1:]):
        if title.strip().startswith(header):
            return body
    return None


def num(s):
    try:
        v = float(s)
        return v if math.isfinite(v) else None
    except (TypeError, ValueError):
        return None


# ---------------------------------------------------------------- netlist
def parse_netlist(text):
    """Return {inst: (cell, {pin: net})} for every cell instance."""
    insts = {}
    for m in re.finditer(r"^\s*(sky130_fd_sc_hd__\w+)\s+(\S+)\s*\((.*?)\);", text, re.S | re.M):
        pins = {}
        for p in re.finditer(r"\.(\w+)\(\s*(\\\S+|[^\s()]+)\s*\)", m.group(3)):
            pins[p.group(1)] = p.group(2).lstrip("\\")
        insts[m.group(2)] = (m.group(1), pins)
    return insts


def connectivity(insts):
    driver, loads = {}, {}
    for name, (cell, pins) in insts.items():
        for pin, net in pins.items():
            if pin in OUTPUT_PINS:
                driver[net] = (name, cell, pin)
            else:
                loads.setdefault(net, []).append((name, cell, pin))
    return driver, loads


def forward(net, insts, loads, via=None):
    """Sinks reachable from net through pass cells. Returns (sinks, pass_cells)."""
    sinks, passed, todo = [], [] if via is None else via, [net]
    while todo:
        n = todo.pop()
        for inst, cell, pin in loads.get(n, []):
            if PASS_CELL.match(cell) and pin == "A":
                passed.append((inst, cell))
                todo.append(insts[inst][1].get("X"))
            elif not DIODE.match(cell):
                sinks.append((inst, cell, pin))
    return sinks, passed


def backward(net, insts, driver):
    """Walk back from net through pass cells; return (source net, pass cells)."""
    passed = []
    while net in driver and PASS_CELL.match(driver[net][1]):
        inst = driver[net][0]
        passed.append((inst, driver[net][1]))
        net = insts[inst][1].get("A")
    return net, passed


def audit_netlist(a):
    print("\n== Netlist connectivity (final/nl/logic_dash_core.nl.v)")
    t = a.text("final", "nl", "logic_dash_core.nl.v")
    if t is None:
        return None
    insts = parse_netlist(t)
    if len(insts) < 1000:
        a.miss(f"netlist parsed only {len(insts)} instances")
        return None
    driver, loads = connectivity(insts)
    flops = {n for n, (c, _) in insts.items() if FLOP.match(c)}
    print(f"  {len(insts)} instances, {len(flops)} dfxtp flip-flops")
    # A second resizer pass can overwrite the count in final/metrics.json.
    holds = sum(bool(re.fullmatch(r"hold\d+", n)) for n in insts)
    print(f"  {holds} hold<number> instances in the final netlist (OpenROAD naming)")
    q_of = {insts[f][1].get("Q"): f for f in flops}
    expected, stage0 = set(), {}
    for port, owner in ASYNC_PORTS.items():
        sinks, passed = forward(port, insts, loads)
        want = f"{owner}.sync_ff[0]"
        ok = (len(sinks) == 1 and sinks[0][2] == "D" and sinks[0][0] in flops
              and insts[sinks[0][0]][1].get("Q") == want)
        if ok:
            expected.add(f"{sinks[0][0]}/D")
            stage0[owner] = sinks[0][0]
            print(f"  {port} -> {[p[0] for p in passed]} -> {sinks[0][0]}/D, Q = {want}")
        else:
            a.fail(f"{port} should reach only the D pin of the flop driving {want}; found {sinks}")
    s0 = stage0.get(SYNC_OWNER)
    s1 = q_of.get(f"{SYNC_OWNER}.sync_ff[1]")
    path = None
    if s0 and s1:
        src, passed = backward(insts[s1][1].get("D"), insts, driver)
        if src == insts[s0][1].get("Q"):
            path = (s0, s1, [c for _, c in passed])
            print(f"  {SYNC_OWNER} stage 0 {s0} Q -> {[p[0] for p in passed]} -> stage 1 {s1}/D "
                  f"(pass cells {path[2]})")
        else:
            a.fail(f"{s1}/D traces back to {src}, not {s0}/Q")
    else:
        a.fail(f"could not identify {SYNC_OWNER} stage 0 ({s0}) and stage 1 ({s1}) flops")
    return {"expected_unconstrained": expected, "path": path}


# ---------------------------------------------------------------- reports
def parse_summary_rpt(a):
    t = a.text(STA_POST, "summary.rpt")
    rows = {}
    if t is None:
        return rows
    for line in t.splitlines():
        cells = [c.strip() for c in line.strip("│ ").split("│")]
        if line.startswith("│") and len(cells) == 13:
            vals = [num(c) for c in cells[1:]]
            if None in vals:
                a.miss(f"summary.rpt row {cells[0]} has a non-numeric field")
                continue
            if cells[0] in rows:
                a.miss(f"summary.rpt has two rows for {cells[0]}")
            rows[cells[0]] = dict(zip(
                ["hold_ws", "hold_r2r", "hold_tns", "hold_vio", "hold_vio_r2r", "setup_ws",
                 "setup_r2r", "setup_tns", "setup_vio", "setup_vio_r2r", "cap", "slew"], vals))
    for c in CORNERS:
        if c not in rows:
            a.miss(f"summary.rpt has no row for {c}")
    extra = set(rows) - set(CORNERS) - {"Overall"}
    if extra:
        a.fail(f"summary.rpt lists unexpected corners {sorted(extra)}")
    return rows


def violators(body, kind):
    m = re.search(rf"^{kind}\n\n.*?\n-+\n(.*?)(?:\n\n|\Z)", body, re.S | re.M)
    return [] if m is None else [ln for ln in m.group(1).splitlines() if "VIOLATED" in ln]


def parse_checks(a, corner, expected_unc):
    t = a.text(STA_POST, corner, "checks.rpt")
    if t is None:
        return None
    if f"= {corner} Corner =" not in t:
        a.miss(f"{corner}/checks.rpt does not name its corner")
    r = {}
    for k in ("slew", "fanout", "cap"):
        m = re.search(rf"^max {k} violation count (\d+)$", t, re.M)
        if m is None:
            a.miss(f"{corner}/checks.rpt has no 'max {k} violation count' line")
        else:
            r[k] = int(m.group(1))
    body = section(t, "report_check_types -max_slew -max_cap -max_fanout -violators")
    if body is None:
        a.miss(f"{corner}/checks.rpt has no report_check_types section")
    else:
        for k, name in (("slew", "max slew"), ("fanout", "max fanout"), ("cap", "max capacitance")):
            listed = len(violators(body, name))
            if k in r and listed != r[k]:
                a.fail(f"{corner}/checks.rpt lists {listed} {name} violators but counts {r[k]}")
    neg = section(t, "report_checks --slack_max -0.01")
    if neg is None:
        a.miss(f"{corner}/checks.rpt has no negative-slack section")
    elif "No paths found." not in neg:
        a.fail(f"{corner}/checks.rpt lists paths with slack below -0.01 ns")
    ann = re.search(r"^Found (\d+) unannotated drivers\.", t, re.M)
    if ann is None:
        a.miss(f"{corner}/checks.rpt has no parasitic annotation count")
    else:
        r["unannotated"] = int(ann.group(1))
    setup = section(t, "check_setup -verbose")
    if setup is None:
        a.miss(f"{corner}/checks.rpt has no check_setup section")
        return r
    warns = re.findall(r"^Warning: (.*)$", setup, re.M)
    m = re.search(r"^Warning: There (?:are|is) (\d+) unconstrained endpoints?\.\n((?:  \S+\n?)*)",
                  setup, re.M)
    listed = set() if m is None else set(m.group(2).split())
    if m and int(m.group(1)) != len(listed):
        a.miss(f"{corner}/checks.rpt counts {m.group(1)} unconstrained endpoints but lists {len(listed)}")
    others = [w for w in warns if "unconstrained endpoint" not in w]
    if others:
        a.fail(f"{corner}/checks.rpt check_setup warnings: {others}")
    r["unconstrained"] = sorted(listed)
    if expected_unc is not None:
        if listed - expected_unc:
            a.fail(f"{corner}: unexpected unconstrained endpoints {sorted(listed - expected_unc)}")
        if expected_unc - listed:
            a.fail(f"{corner}: async sync inputs not reported unconstrained {sorted(expected_unc - listed)}")
    return r


def parse_power(a, corner):
    t = a.text(STA_POST, corner, "power.rpt")
    if t is None:
        return None
    if f"= {corner} Corner =" not in t:
        a.miss(f"{corner}/power.rpt does not name its corner")
        return None
    if not re.search(r"^Group\s+Internal\s+Switching\s+Leakage\s+Total\s*$", t, re.M) \
            or "Power (Watts)" not in t:
        a.miss(f"{corner}/power.rpt header is not Internal/Switching/Leakage/Total in watts")
        return None
    m = re.search(r"^Total\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+100\.0%", t, re.M)
    vals = [num(v) for v in m.groups()] if m else [None]
    if None in vals or not all(math.isfinite(v) and 0 <= v < 1 for v in vals):
        a.miss(f"{corner}/power.rpt has no parsable Total row")
        return None
    if not math.isclose(sum(vals[:3]), vals[3], rel_tol=2e-6):
        a.fail(f"{corner}/power.rpt components do not sum to total")
    return dict(zip(("internal", "switching", "leakage", "total"), vals))


def signoff_sdc(a, strict):
    """Check that post-route STA read the signoff SDC in every corner and print
    its design-rule limits. Returns the PnR SDC named in resolved.json."""
    t = a.text("resolved.json")
    try:
        cfg = json.loads(t) if t else {}
    except json.JSONDecodeError as e:
        a.miss(f"resolved.json is not valid JSON ({e})")
        cfg = {}
    sign, pnr = cfg.get("SIGNOFF_SDC_FILE"), cfg.get("PNR_SDC_FILE")
    print(f"  SIGNOFF_SDC_FILE {sign}; PNR_SDC_FILE {pnr}")
    if not (isinstance(sign, str) and sign.startswith("/design/")):
        a.miss(f"resolved.json SIGNOFF_SDC_FILE is {sign!r}")
        return pnr
    for c in CORNERS:
        p = a.path(STA_POST, c, "sta.log")
        if not os.path.isfile(p):
            a.miss(f"{STA_POST}/{c}/sta.log does not exist")
            continue
        with open(p, encoding="utf-8", errors="replace") as f:
            head = "".join(line for _, line in zip(range(200), f))
        read = re.findall(r"^Reading design constraints file at '([^']+)'", head, re.M)
        if not read:
            a.miss(f"{STA_POST}/{c}/sta.log does not record which SDC it read")
        elif read != [sign]:
            a.fail(f"{c}: post-route STA read {read}, not the signoff SDC {sign}")
    host = a.path("..", "..", sign[len("/design/"):])
    if os.path.realpath(host) != os.path.realpath(a.path("..", "..", "src", "sky130_core.sdc")):
        a.fail(f"signoff SDC {sign} is not src/sky130_core.sdc, which the targeted STA reads")
    if not os.path.isfile(host):
        a.miss(f"signoff SDC {host} does not exist")
        return pnr
    s = open(host, encoding="utf-8", errors="replace").read()
    lim = {}
    for k in ("max_transition", "max_fanout", "max_capacitance"):
        m = re.search(rf"^set_{k}\s+(\S+)\s+\[current_design\]", s, re.M)
        lim[k] = num(m.group(1)) if m else None
    print(f"  design-rule limits set by the signoff SDC: {lim} (None = library limit only)")
    if strict and (lim["max_transition"] is None or lim["max_fanout"] is None):
        a.miss("signoff SDC sets no max transition or max fanout; --require-electrical needs both")
    return pnr


def path_blocks(text):
    return [b for b in re.split(r"\n(?=Startpoint: )", text) if b.startswith("Startpoint: ")]


def listed_path(a, rel, s0, s1):
    """Slack of the s0 -> s1 path if the report lists it; None if not listed."""
    t = a.text(*rel)
    if t is None:
        return "missing"
    post = rel[0] == STA_POST
    blocks = path_blocks(t)
    if post and (f"= {rel[1]} Corner =" not in t or not blocks):
        a.miss(f"{'/'.join(rel)}: wrong corner or missing hold paths")
        return "missing"
    worst = None
    for b in blocks:
        if post and not re.search(r"^Path Type: min$", b, re.M):
            a.miss(f"{'/'.join(rel)}: expected Path Type: min")
            return "missing"
        if re.match(rf"Startpoint: {re.escape(s0)} ", b) and re.search(rf"^Endpoint: {re.escape(s1)} ", b, re.M):
            m = re.search(r"^\s*(-?\d+\.\d+)\s+slack \((MET|VIOLATED)\)", b, re.M)
            if m is None:
                a.miss(f"{os.path.join(*rel)}: path {s0} -> {s1} has no slack line")
                return "missing"
            cells = re.findall(r"\(sky130_fd_sc_hd__(dlygate\w+|dlymetal\w+|buf_\w+)\)", b)
            slack = float(m.group(1))
            if post and (slack < 0 or m.group(2) == "VIOLATED"):
                a.fail(f"{'/'.join(rel)}: interstage hold violation {slack} ns")
            if worst is None or slack < worst[0]:
                worst = slack, sorted(set(cells))
    return worst


# ---------------------------------------------------------------- targeted STA
STA_TCL = """read_liberty /pdk/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__{pvt}.lib
read_verilog logic_dash_core.nl.v
link_design logic_dash_core
read_spef logic_dash_core.{rc}.spef
read_sdc sky130_core.sdc
set_propagated_clock [all_clocks]
report_parasitic_annotation -report_unannotated
report_checks -path_delay min -from {s0}/CLK -to {s1}/D -digits 6 -fields {{slew cap}}
report_checks -path_delay max -from {s0}/CLK -to {s1}/D -digits 6
report_check_types -max_slew -max_capacitance -max_fanout -digits 6
report_checks -path_delay min -from [get_ports rst] -digits 6
"""
DRC_KINDS = (("slew", "max slew"), ("cap", "max capacitance"), ("fanout", "max fanout"))


def sha256(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


def sta_manifest(a, sta_dir, pdk):
    """Bind each replay to its physical inputs and the exact reports collected."""
    files = {"netlist": a.path("final", "nl", "logic_dash_core.nl.v"),
             "sdc": a.path("..", "..", "src", "sky130_core.sdc")}
    for c in CORNERS:
        rc, pvt = c.split("_", 1)
        files[rc] = a.path("final", "spef", rc, f"logic_dash_core.{rc}.spef")
        files[pvt] = os.path.join(pdk, "sky130A", "libs.ref", "sky130_fd_sc_hd", "lib",
                                  f"sky130_fd_sc_hd__{pvt}.lib")
        for suffix in ("tcl", "log"):
            name = f"interstage-{c}.{suffix}"
            files[name] = os.path.join(sta_dir, name)
    return {name: sha256(path) for name, path in files.items()}


def run_sta(a, sta_dir, s0, s1, pdk):
    os.makedirs(sta_dir, exist_ok=False)
    nl = a.path("final", "nl", "logic_dash_core.nl.v")
    shutil.copy(nl, sta_dir)
    src_sdc = os.path.join(a.run, "..", "..", "src", "sky130_core.sdc")
    shutil.copy(src_sdc, os.path.join(sta_dir, "sky130_core.sdc"))
    for rc in ("min", "nom", "max"):
        shutil.copy(a.path("final", "spef", rc, f"logic_dash_core.{rc}.spef"), sta_dir)
    for c in CORNERS:
        rc, pvt = c.split("_", 1)
        open(os.path.join(sta_dir, f"interstage-{c}.tcl"), "w").write(
            STA_TCL.format(pvt=pvt, rc=rc, s0=s0, s1=s1))
    script = "; ".join(f"sta -no_splash -exit interstage-{c}.tcl > interstage-{c}.log 2>&1 "
                       f"|| echo 'Error: sta exit status' $? >> interstage-{c}.log" for c in CORNERS)
    cmd = ["docker", "run", "--rm", "--network", "none", "--pull", "never",
           "--user", f"{os.getuid()}:{os.getgid()}", "-e", "HOME=/tmp",
           "-v", f"{os.path.abspath(sta_dir)}:/work", "-v", f"{pdk}:/pdk:ro", "-w", "/work",
           IMAGE, "sh", "-c", script]
    print(f"  running OpenSTA in {IMAGE} ({len(CORNERS)} corners)")
    rc = subprocess.run(cmd, check=False).returncode
    if rc:
        a.miss(f"docker/OpenSTA exited {rc}")
    else:
        with open(os.path.join(sta_dir, "manifest.json"), "x") as f:
            json.dump(sta_manifest(a, sta_dir, pdk), f, indent=2)
    for rc in ("min", "nom", "max"):  # copies of evidence; keep the logs only
        os.remove(os.path.join(sta_dir, f"logic_dash_core.{rc}.spef"))


BLACKBOX_OK = re.compile(r"^Warning: logic_dash_core\.nl\.v line \d+, module "
                         r"sky130_(fd_sc_hd__(fill|decap|tapvpwrvgnd)|ef_sc_hd__decap)_\d+ not found\. "
                         r"Creating black box for \S+\.$")


def parse_sta(a, sta_dir, s0, s1, unannotated, pdk):
    out = {}
    with open(os.path.join(sta_dir, "manifest.json")) as f:
        recorded = json.load(f)
    if recorded != sta_manifest(a, sta_dir, pdk):
        a.miss(f"targeted STA manifest mismatch in {sta_dir}")
        return out
    for c in CORNERS:
        p = os.path.join(sta_dir, f"interstage-{c}.log")
        if not os.path.isfile(p):
            a.miss(f"targeted STA log {p} does not exist")
            continue
        t = open(p).read()
        if re.search(r"^Error", t, re.M):
            a.miss(f"targeted STA log for {c} reports an error")
            continue
        bad = [ln for ln in t.splitlines() if ln.startswith("Warning") and not BLACKBOX_OK.match(ln)]
        if bad:
            a.miss(f"targeted STA log for {c} has unexpected warnings: {bad[:3]}")
            continue
        ann = re.search(r"^Found (\d+) unannotated drivers\.", t, re.M)
        if ann is None or (c in unannotated and int(ann.group(1)) != unannotated[c]):
            a.miss(f"targeted STA log for {c}: unannotated drivers "
                   f"{ann.group(1) if ann else 'not reported'}, signoff checks.rpt {unannotated.get(c)}")
            continue
        blocks = path_blocks(t)
        found = {}
        for b in blocks:
            if not (re.match(rf"Startpoint: {re.escape(s0)} ", b) and re.search(rf"^Endpoint: {re.escape(s1)} ", b, re.M)):
                continue
            kind = re.search(r"^Path Type: (min|max)", b, re.M)
            m = re.search(r"^\s*(-?\d+\.\d+)\s+slack \((MET|VIOLATED)\)", b, re.M)
            if kind and m:
                if kind.group(1) in found:
                    a.miss(f"{c}: duplicate {kind.group(1)} targeted path")
                if m.group(2) == "VIOLATED":
                    a.fail(f"{c}: targeted {kind.group(1)} path violated")
                found[kind.group(1)] = float(m.group(1))
        if set(found) != {"min", "max"}:
            a.miss(f"targeted STA log for {c} lacks the min and max {s0} -> {s1} paths")
            continue
        tcl = open(os.path.join(sta_dir, f"interstage-{c}.tcl")).read()
        if "report_check_types" in tcl:  # absent from targeted runs made before this check existed
            drc = {}
            for k, name in DRC_KINDS:
                m = re.search(rf"^{name}\n\n[^\n]*\n-+\n(\S+)\s+(\S+)\s+(\S+)\s+(\S+) \((MET|VIOLATED)\)$",
                              t, re.M)
                vals = [num(v) for v in m.groups()[1:4]] if m else [None]
                if None in vals:
                    a.miss(f"targeted STA log for {c} has no parsable '{name}' worst-pin line")
                    continue
                drc[k] = (m.group(1), *vals)
            rst = [b for b in blocks if b.startswith("Startpoint: rst ")]
            m = re.search(r"^\s*(-?\d+\.\d+)\s+slack \((MET|VIOLATED)\)", rst[0], re.M) if len(rst) == 1 else None
            if m is None or not re.search(r"^Path Type: min$", rst[0], re.M):
                a.miss(f"targeted STA log for {c} lacks exactly one min path from rst")
                continue
            found["drc"], found["rst"] = drc, float(m.group(1))
        out[c] = found
    return out


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("run")
    ap.add_argument("--sta-dir")
    ap.add_argument("--run-sta", action="store_true")
    ap.add_argument("--require-electrical", action="store_true",
                    help="Fail on any extracted slew, capacitance or fanout violation")
    ap.add_argument("--pdk", default=os.environ.get("PDK_ROOT") or os.path.expanduser("~/.local/share/logic-dash-eda/pdk"))
    args = ap.parse_args()
    if args.run_sta and not args.sta_dir:
        ap.error("--run-sta requires --sta-dir pointing to a new directory")
    a = Audit(args.run)
    print(f"Audit of {os.path.abspath(args.run)}")
    global STA_POST
    post = sorted(d for d in os.listdir(args.run) if re.fullmatch(r"\d+-openroad-stapostpnr", d)) \
        if os.path.isdir(args.run) else []
    if len(post) != 1:
        a.miss(f"expected one post-route STA step (*-openroad-stapostpnr), found {post}")
    STA_POST = post[-1] if post else "missing-openroad-stapostpnr"
    print(f"post-route STA step: {STA_POST}")

    print("\n== final/metrics.json")
    mt = a.text("final", "metrics.json")
    try:
        m = json.loads(mt) if mt else {}
    except json.JSONDecodeError as e:
        a.miss(f"final/metrics.json is not valid JSON ({e})")
        m = {}
    mc = {k.split("corner:")[1] for k in m if "__corner:" in k and "timing__setup__ws" in k}
    if m and mc != set(CORNERS):
        if set(CORNERS) - mc:
            a.miss(f"metrics.json lacks corners {sorted(set(CORNERS) - mc)}")
        if mc - set(CORNERS):
            a.fail(f"metrics.json has unexpected corners {sorted(mc - set(CORNERS))}")

    def metric(key, corner=None):
        k = f"{key}__corner:{corner}" if corner else key
        v = m.get(k)
        if not isinstance(v, (int, float)) or isinstance(v, bool) or not math.isfinite(v):
            a.miss(f"metrics.json {k} is {v!r}")
            return None
        return v

    print("\n== Constraints")
    pnr_sdc = signoff_sdc(a, args.require_electrical)

    nl = audit_netlist(a)
    exp_unc = nl["expected_unconstrained"] if nl and len(nl["expected_unconstrained"]) == 3 else None
    summ = parse_summary_rpt(a)

    print("\n== Extracted corners (metrics.json, cross-checked with summary.rpt and checks.rpt)")
    print("corner              setup_ws   hold_ws setup_v hold_v slew cap fanout unconstr  power_mW")
    powers, unannotated = {}, {}
    for c in CORNERS:
        if not os.path.isdir(a.path(STA_POST, c)):
            a.miss(f"{STA_POST}/{c} does not exist")
            continue
        g = {k: metric(k, c) for k in ("timing__setup__ws", "timing__hold__ws", "timing__setup_vio__count",
                                       "timing__hold_vio__count", "design__max_slew_violation__count",
                                       "design__max_cap_violation__count", "design__max_fanout_violation__count")}
        chk = parse_checks(a, c, exp_unc) or {}
        if "unannotated" in chk:
            unannotated[c] = chk["unannotated"]
        pw = parse_power(a, c)
        powers[c] = pw
        s = summ.get(c)
        if s and None not in g.values():
            pairs = [("setup_ws", "timing__setup__ws", TOL), ("hold_ws", "timing__hold__ws", TOL),
                     ("setup_vio", "timing__setup_vio__count", 0), ("hold_vio", "timing__hold_vio__count", 0),
                     ("slew", "design__max_slew_violation__count", 0), ("cap", "design__max_cap_violation__count", 0)]
            for sk, mk, tol in pairs:
                if abs(s[sk] - g[mk]) > tol:
                    a.fail(f"{c}: summary.rpt {sk} {s[sk]} disagrees with metrics.json {g[mk]}")
        for ck, mk in (("slew", "design__max_slew_violation__count"), ("cap", "design__max_cap_violation__count"),
                       ("fanout", "design__max_fanout_violation__count")):
            if ck in chk and g[mk] is not None and chk[ck] != g[mk]:
                a.fail(f"{c}: checks.rpt {ck} count {chk[ck]} disagrees with metrics.json {g[mk]}")
            if args.require_electrical and g[mk]:
                a.fail(f"{c}: {g[mk]} {ck} violations")
        def f(v, fmt):
            return format(v, fmt) if v is not None else "?"
        unc = len(chk["unconstrained"]) if "unconstrained" in chk else None
        print(f"{c:18} {f(g['timing__setup__ws'], '9.3f')} {f(g['timing__hold__ws'], '9.3f')} "
              f"{f(g['timing__setup_vio__count'], '7')} {f(g['timing__hold_vio__count'], '6')} "
              f"{f(g['design__max_slew_violation__count'], '4')} {f(g['design__max_cap_violation__count'], '3')} "
              f"{f(g['design__max_fanout_violation__count'], '6')} {f(unc, '8')} "
              f"{f(pw['total'] * 1e3 if pw else None, '9.4f')}")
        if g["timing__setup_vio__count"] or g["timing__hold_vio__count"]:
            a.fail(f"{c}: setup/hold violations")
        if (g["timing__setup__ws"] or 0) < 0 or (g["timing__hold__ws"] or 0) < 0:
            a.fail(f"{c}: negative worst slack")

    print("\n== Power by corner (power.rpt Total row, watts converted to mW; OpenSTA default activity)")
    print("corner              internal switching  leakage    total")
    for c, pw in powers.items():
        if pw:
            print(f"{c:18} {pw['internal']*1e3:9.4f} {pw['switching']*1e3:9.4f} "
                  f"{pw['leakage']*1e3:8.5f} {pw['total']*1e3:8.4f}")
    pt = metric("power__total")
    if pt is not None and all(powers.get(c) for c in CORNERS):
        match = [c for c in CORNERS if abs(powers[c]["total"] - pt) < 1e-9]
        print(f"  metrics.json power__total = {pt*1e3:.4f} mW matches corner(s) {match or 'none'}")
        if not match:
            a.fail("power__total does not match any corner")

    print("\n== Signoff metrics (final/metrics.json)")
    gates = {"route__drc_errors": 0, "magic__drc_error__count": 0, "klayout__drc_error__count": 0,
             "magic__illegal_overlap__count": 0, "design__xor_difference__count": 0,
             "design__lvs_error__count": 0, "design__disconnected_pin__count": 0,
             "design__power_grid_violation__count": 0, "antenna__violating__nets": 0,
             "antenna__violating__pins": 0, "route__antenna_violation__count": 0,
             "timing__unannotated_net_filtered__count": 0}
    for k, want in gates.items():
        v = metric(k)
        print(f"  {k} {v}")
        if v is not None and v != want:
            a.fail(f"{k} = {v}, expected {want}")
    for k in ("design__die__area", "design__instance__area", "design__instance__utilization",
              "design__instance__count__class:sequential_cell",
              "clock__skew__worst_hold", "clock__skew__worst_setup", "timing__unannotated_net__count",
              "ir__drop__worst"):
        print(f"  {k} {metric(k)}")
    print(f"  hold buffers reported by last repair pass: {metric('design__instance__count__hold_buffer')}")

    print(f"\n== {SYNC_OWNER} stage 0 -> stage 1 hold path")
    path = nl["path"] if nl else None
    if path is None:
        a.miss("stage-0/stage-1 instances unknown; path not checked")
    else:
        s0, s1, _ = path
        print(f"  (steps before {STA_POST} time the design with the PnR SDC {pnr_sdc}; "
              f"{STA_POST} and the targeted STA use the signoff SDC)")
        steps = sorted(d for d in os.listdir(a.run) if re.match(r"\d+-openroad-sta", d))
        reports = []
        for d in steps:
            sub = [c for c in CORNERS if os.path.isdir(a.path(d, c))]
            reports += [(d, c, "min.rpt") for c in sub] if sub else [(d, "min.rpt")]
        for rel in reports:
            if not os.path.isfile(a.path(*rel)) and len(rel) == 2:
                continue  # step without a top-level min.rpt (corner folders hold them)
            r = listed_path(a, rel, s0, s1)
            label = "/".join(rel)
            if r is None:
                print(f"  {label}: NOT LISTED (outside the report's path list)")
            elif r != "missing":
                print(f"  {label}: {r[0]:.6f} ns, pass cells {r[1]}")
        listed = {c: listed_path(a, (STA_POST, c, "min.rpt"), s0, s1) for c in CORNERS}
        if args.sta_dir:
            if args.run_sta:
                run_sta(a, args.sta_dir, s0, s1, args.pdk)
            direct = parse_sta(a, args.sta_dir, s0, s1, unannotated, args.pdk)
            print("  targeted OpenSTA (routed netlist, matching SPEF, signoff SDC, propagated clock):")
            for c in CORNERS:
                if c not in direct:
                    continue
                lr = listed[c]
                note = "not listed in min.rpt" if lr is None else (
                    f"min.rpt {lr[0]:.6f}" if lr != "missing" else "min.rpt missing")
                print(f"    {c:18} hold {direct[c]['min']:9.6f}  setup {direct[c]['max']:9.6f}  ({note})")
                if isinstance(lr, tuple) and abs(lr[0] - direct[c]["min"]) > 1e-5:
                    a.fail(f"{c}: targeted hold slack {direct[c]['min']} differs from min.rpt {lr[0]}")
                if direct[c]["min"] < 0 or direct[c]["max"] < 0:
                    a.fail(f"{c}: interstage path violates")
            print("  targeted OpenSTA worst design-rule margins (pin, limit, value, slack) and rst-input hold slack:")
            for c in CORNERS:
                if c not in direct:
                    continue
                if "drc" not in direct[c]:
                    print(f"    {c:18} not recorded in this STA directory")
                    continue
                parts = []
                for k, _ in DRC_KINDS:
                    if k in direct[c]["drc"]:
                        pin, lim, val, sl = direct[c]["drc"][k]
                        parts.append(f"{k} {pin} {lim:g} {val:.6f} {sl:+.6f}")
                        if sl < 0 and args.require_electrical:
                            a.fail(f"{c}: targeted STA {k} slack {sl} at {pin}")
                print(f"    {c:18} {'; '.join(parts)}; rst hold {direct[c]['rst']:+.6f}")
                if direct[c]["rst"] < 0:
                    a.fail(f"{c}: hold from rst violates ({direct[c]['rst']} ns)")
        else:
            for c in CORNERS:
                if listed[c] is None:
                    a.miss(f"{c}: interstage path not listed in min.rpt and no targeted STA given (UNVERIFIED)")

    print()
    if a.missing:
        print(f"RESULT: EVIDENCE INCOMPLETE ({len(a.missing)} missing/malformed, {len(a.failed)} failed)")
        return 2
    if a.failed:
        print(f"RESULT: FAIL ({len(a.failed)} failed checks)")
        return 1
    electrical = "passed" if args.require_electrical else "reported only"
    print("RESULT: PASS (setup/hold, DRC, LVS, antenna, XOR, PDN and endpoint checks passed, "
          f"max slew/cap/fanout {electrical})")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, json.JSONDecodeError) as exc:
        print(f"RESULT: EVIDENCE INCOMPLETE ({exc})")
        sys.exit(2)
