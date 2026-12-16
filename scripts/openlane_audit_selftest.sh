#!/usr/bin/env bash
# Negative tests for scripts/openlane_summary.py. Each case copies the audited
# evidence of one OpenLane run into a disposable directory, applies one defect
# and checks that the audit exits with the expected status (0 pass, 1 failed
# check, 2 missing or malformed evidence). The original run is never modified.
# Usage (WSL bash, repo root):
#   bash scripts/openlane_audit_selftest.sh RUN_DIR [OLD_PARSER [STA_DIR]]
# OLD_PARSER (or '-') is also run on each copy to show how it reported it.
# STA_DIR holds targeted interstage STA logs made by openlane_summary.py
# --run-sta for this run; with it every case is audited with --sta-dir and the
# targeted-STA cases are added.
set -uo pipefail
run=$(realpath "${1:?Usage: openlane_audit_selftest.sh RUN_DIR [OLD_PARSER [STA_DIR]]}")
old=${2:-}; [[ $old == - ]] && old=
sta=${3:-}
here=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/openlane-audit.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
post=$(basename "$(ls -d "$run"/*-openroad-stapostpnr | tail -1)")
fails=0

base="$scratch/base"
mkdir -p "$base/final"
cp -r "$run/final/metrics.json" "$run/final/nl" "$base/final/"
cp "$run/resolved.json" "$base/" || exit 2
for d in "$run"/*-openroad-sta*; do
    rsync -a --exclude '*.sdf' --exclude '*.lib' --exclude 'sta.log' "$d" "$base/"
done
# The audit reads only the head of each post-route sta.log (about 16 MB each).
for log in "$run/$post"/*/sta.log; do
    c=$(basename "$(dirname "$log")")
    head -n 200 "$log" > "$base/$post/$c/sta.log" || exit 2
done
mkdir -p "$scratch/src" || exit 2
cp "$run/../../src/sky130_core.sdc" "$scratch/src/" || exit 2
if [[ -n $sta ]]; then
    cp -r "$run/final/spef" "$base/final/" || exit 2
    rsync -a --include 'interstage-*' --include 'manifest.json' --exclude '*' "$sta/" "$base/sta/" || exit 2
fi

# A hold violation reported consistently in metrics.json and summary.rpt.
hold_violation() {
    python3 - "$post" <<'PY'
import json, sys
c = "nom_tt_025C_1v80"
m = json.load(open("final/metrics.json"))
m[f"timing__hold__ws__corner:{c}"] = -0.1
m[f"timing__hold_vio__count__corner:{c}"] = 1
json.dump(m, open("final/metrics.json", "w"))
p = f"{sys.argv[1]}/summary.rpt"
rows = open(p, encoding="utf-8").read().split("\n")
for i, r in enumerate(rows):
    if r.startswith(f"│ {c}"):
        cells = r.split("│")
        cells[2], cells[5] = " -0.1000  ", " 1        "
        rows[i] = "│".join(cells)
open(p, "w", encoding="utf-8").write("\n".join(rows))
PY
}

# One extracted slew violation recorded consistently in metrics.json,
# summary.rpt and checks.rpt: the default audit reports it, the strict one fails.
consistent_slew() {
    python3 - "$post" <<'PY'
import json, sys
c = "max_ss_100C_1v60"
m = json.load(open("final/metrics.json"))
m[f"design__max_slew_violation__count__corner:{c}"] = 1
json.dump(m, open("final/metrics.json", "w"))
p = f"{sys.argv[1]}/summary.rpt"
rows = open(p, encoding="utf-8").read().split("\n")
for i, r in enumerate(rows):
    if r.startswith(f"│ {c}"):
        cells = r.split("│")
        cells[13] = " 1        "
        rows[i] = "│".join(cells)
open(p, "w", encoding="utf-8").write("\n".join(rows))
p = f"{sys.argv[1]}/{c}/checks.rpt"
t = open(p, encoding="utf-8").read()
t = t.replace("max slew violation count 0\n", "max slew violation count 1\n", 1)
i = t.index(" Corner ", t.index("report_check_types -max_slew -max_cap -max_fanout -violators"))
i = t.index("\n", i) + 1
t = t[:i] + ("\nmax slew\n\nPin                                        Limit        Slew       Slack\n"
             + "-" * 72 + "\n_x_/Y                                    0.750000    0.760000   -0.010000 (VIOLATED)\n\n") + t[i:]
open(p, "w", encoding="utf-8").write(t)
PY
}

flags=()
check() {  # name expected_status defect-command
    local name=$1 want=$2; shift 2
    local dir="$scratch/runs/$name"
    mkdir -p "$scratch/runs" || exit 2
    cp -a "$base" "$dir" || exit 2
    (cd "$dir" && eval "$@") || { echo "Cannot apply defect $name"; exit 2; }
    local extra=(); [[ -d $dir/sta ]] && extra=(--sta-dir "$dir/sta")
    python3 "$here/openlane_summary.py" "$dir" "${extra[@]}" "${flags[@]}" > "$scratch/$name.log" 2>&1
    local got=$?
    local verdict=ok
    if [[ $got != "$want" ]] || ! grep -q '^RESULT:' "$scratch/$name.log"; then
        verdict=WRONG; fails=$((fails+1))
    fi
    echo "== case $name: defect '$*' -> exit $got (expected $want) $verdict"
    grep -E '!! |^RESULT' "$scratch/$name.log" | sed 's/^/   /'
    if [[ -n $old ]]; then
        python3 "$old" "$dir" > "$scratch/$name.old.log" 2>&1
        local oldst=$?
        echo "   old parser: exit $oldst, $(grep -cE '^(min|nom|max)_' "$scratch/$name.old.log") corner rows," \
             "$(grep -c 'checks.rpt: ' "$scratch/$name.old.log") endpoint lines" \
             "($(grep -c 'checks.rpt: 3$' "$scratch/$name.old.log") show 3, $(grep -c 'checks.rpt: 0$' "$scratch/$name.old.log") show 0)" \
             "$(grep -q Traceback "$scratch/$name.old.log" && echo ', crashed with a traceback')"
    fi
    rm -rf "$dir"  # each copy holds the netlist and SPEF; keep scratch usage to one case at a time
}

check intact 0 true
check missing_report 2 "rm $post/max_ss_100C_1v60/checks.rpt"
check missing_corner 2 "rm -r $post/nom_ss_100C_1v60"
check endpoint_renamed 1 "sed -i '/^Warning: There are 3 unconstrained endpoints/{n;s#.*#  bogus/D#;}' $post/min_ff_n40C_1v95/checks.rpt"
check endpoint_record_dropped 1 "sed -i '/^Warning: There are 3 unconstrained endpoints/,+3d' $post/nom_tt_025C_1v80/checks.rpt"
check power_row_corrupt 2 "sed -i 's/^Total .*/Total  garbage/' $post/max_tt_025C_1v80/power.rpt"
check metric_missing 2 "python3 -c \"import json;p='final/metrics.json';m=json.load(open(p));m.pop('timing__hold__ws__corner:min_ff_n40C_1v95');json.dump(m,open(p,'w'))\""
check count_mismatch 1 "sed -i 's/^max slew violation count .*/max slew violation count 99999/' $post/max_ss_100C_1v60/checks.rpt"
check metric_nan 2 "python3 -c \"import json;p='final/metrics.json';m=json.load(open(p));m['timing__setup__ws__corner:max_ss_100C_1v60']=float('nan');json.dump(m,open(p,'w'))\""
check hold_violation 1 hold_violation
check summary_nan 2 "sed -i -E 's/^(│ nom_tt[^│]*│)[^│]*/\\1 NaN /' $post/summary.rpt"
check extra_corner 1 "sed -i '/^│ nom_tt/{p;s/nom_tt/bogus/;}' $post/summary.rpt"
check mislabeled_hold 2 "sed -i 's/Path Type: min/Path Type: max/' $post/min_ff_n40C_1v95/min.rpt"
check listed_hold_violation 1 "if [[ -d sta ]]; then mv sta unused; fi; sed -i '/endless_button.sync_ff\\[0\\]/,/slack (MET)/s/slack (MET)/slack (VIOLATED)/' $post/min_ff_n40C_1v95/min.rpt"
check corrupt_total 1 "sed -i -E 's/^(Total +)[^ ]+/\\10.333/' $post/max_ss_100C_1v60/power.rpt"
check sdc_wrong_file 1 "sed -i \"s#^Reading design constraints file at '[^']*'#Reading design constraints file at '/design/src/repair.sdc'#\" $post/max_ff_n40C_1v95/sta.log"
check sdc_record_missing 2 "sed -i '/^Reading design constraints file at/d' $post/nom_tt_025C_1v80/sta.log"
check slew_reported 0 consistent_slew
flags=(--require-electrical)
check strict_intact 0 true
check strict_slew 1 consistent_slew
check strict_metric_missing 2 "python3 -c \"import json;p='final/metrics.json';m=json.load(open(p));m.pop('design__max_fanout_violation__count__corner:nom_tt_025C_1v80');json.dump(m,open(p,'w'))\""
flags=()
if [[ -n $sta ]]; then
    # Model a bad tool output that was already present when hashes were recorded.
    refresh_log() {
        python3 - "$1" <<'PY'
import hashlib, json, sys
name = "interstage-" + sys.argv[1] + ".log"
manifest = json.load(open("sta/manifest.json"))
manifest[name] = hashlib.sha256(open("sta/" + name, "rb").read()).hexdigest()
json.dump(manifest, open("sta/manifest.json", "w"))
PY
    }
    check sta_slack_tampered 2 "sed -i 's/slack (MET)/slack (VIOLATED)/' sta/interstage-min_ff_n40C_1v95.log"
    check sta_log_missing 2 "rm sta/interstage-nom_tt_025C_1v80.log"
    check sta_stale_netlist 2 "echo '// stale' >> final/nl/logic_dash_core.nl.v"
    check sta_stale_spef 2 "echo '// stale' >> final/spef/min/logic_dash_core.min.spef"
    check sta_stale_tcl 2 "echo '# stale' >> sta/interstage-max_ss_100C_1v60.tcl"
    check sta_unexpected_warning 2 "echo 'Warning: logic_dash_core.max.spef line 9, net foo not found.' >> sta/interstage-max_ss_100C_1v60.log && refresh_log max_ss_100C_1v60"
    check sta_duplicate_path 2 "sed -n '/^Startpoint:/,\$p' sta/interstage-min_ff_n40C_1v95.log > duplicate && cat duplicate >> sta/interstage-min_ff_n40C_1v95.log && refresh_log min_ff_n40C_1v95"
    check sta_violated 1 "sed -i 's/slack (MET)/slack (VIOLATED)/' sta/interstage-min_ff_n40C_1v95.log && refresh_log min_ff_n40C_1v95"
    if grep -q report_check_types "$sta/interstage-max_ss_100C_1v60.tcl"; then
        check sta_drc_record_missing 2 "sed -i '/^max slew\$/,/^\$/d' sta/interstage-max_ss_100C_1v60.log && refresh_log max_ss_100C_1v60"
        rst_violation() {
            python3 - <<'PY'
import re
p = "sta/interstage-max_ff_n40C_1v95.log"
t = open(p).read()
i = t.index("Startpoint: rst ")
open(p, "w").write(t[:i] + re.sub(r"-?\d+\.\d+(\s+slack) \(MET\)", r"-0.100000\1 (VIOLATED)", t[i:], count=1))
PY
        }
        check sta_rst_hold_violated 1 "rst_violation && refresh_log max_ff_n40C_1v95"
    fi
fi
# Cases that edit the shared signoff SDC copy run last.
check sdc_limit_missing_reported 0 "if [[ -d sta ]]; then mv sta unused; fi; sed -i '/^set_max_transition/d' ../../src/sky130_core.sdc"
flags=(--require-electrical)
check strict_sdc_limit_missing 2 "if [[ -d sta ]]; then mv sta unused; fi; sed -i '/^set_max_transition/d' ../../src/sky130_core.sdc"
flags=()
if [[ -n $sta ]]; then
    check sta_stale_sdc 2 "echo '# stale' >> ../../src/sky130_core.sdc"
fi

echo
if [[ $fails == 0 ]]; then echo "SELFTEST PASS: every case produced its expected status"; exit 0; fi
echo "SELFTEST FAIL: $fails case(s) produced the wrong status"; exit 1
