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
for d in "$run"/*-openroad-sta*; do
    rsync -a --exclude '*.sdf' --exclude '*.lib' --exclude 'sta.log' "$d" "$base/"
done
[[ -n $sta ]] && rsync -a --include 'interstage-*' --include 'netlist.sha256' --exclude '*' "$sta/" "$base/sta/"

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

check() {  # name expected_status defect-command
    local name=$1 want=$2; shift 2
    local dir="$scratch/$name"
    cp -a "$base" "$dir"
    (cd "$dir" && eval "$@")
    local extra=(); [[ -d $dir/sta ]] && extra=(--sta-dir "$dir/sta")
    python3 "$here/openlane_summary.py" "$dir" "${extra[@]}" > "$scratch/$name.log" 2>&1
    local got=$?
    local verdict=ok; [[ $got == "$want" ]] || { verdict=WRONG; fails=$((fails+1)); }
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
}

check intact 0 true
check missing_report 2 "rm $post/max_ss_100C_1v60/checks.rpt"
check missing_corner 2 "rm -r $post/nom_ss_100C_1v60"
check endpoint_renamed 1 "sed -i 's#^  _8408_/D\$#  _8409_/D#' $post/min_ff_n40C_1v95/checks.rpt"
check endpoint_record_dropped 1 "sed -i '/^Warning: There are 3 unconstrained endpoints/,+3d' $post/nom_tt_025C_1v80/checks.rpt"
check power_row_corrupt 2 "sed -i 's/^Total .*/Total  garbage/' $post/max_tt_025C_1v80/power.rpt"
check metric_missing 2 "python3 -c \"import json;p='final/metrics.json';m=json.load(open(p));m.pop('timing__hold__ws__corner:min_ff_n40C_1v95');json.dump(m,open(p,'w'))\""
check count_mismatch 1 "sed -i 's/^max slew violation count 28/max slew violation count 27/' $post/max_ss_100C_1v60/checks.rpt"
check metric_nan 2 "python3 -c \"import json;p='final/metrics.json';m=json.load(open(p));m['timing__setup__ws__corner:max_ss_100C_1v60']=float('nan');json.dump(m,open(p,'w'))\""
check hold_violation 1 hold_violation
if [[ -n $sta ]]; then
    check sta_slack_tampered 1 "sed -i -E 's/^( +)0\.293784( +slack)/\\10.293000\\2/' sta/interstage-min_ff_n40C_1v95.log"
    check sta_log_missing 2 "rm sta/interstage-nom_tt_025C_1v80.log"
    check sta_stale_netlist 2 "echo 0000 > sta/netlist.sha256"
    check sta_unexpected_warning 2 "echo 'Warning: logic_dash_core.max.spef line 9, net foo not found.' >> sta/interstage-max_ss_100C_1v60.log"
fi

echo
if [[ $fails == 0 ]]; then echo "SELFTEST PASS: every case produced its expected status"; exit 0; fi
echo "SELFTEST FAIL: $fails case(s) produced the wrong status"; exit 1
