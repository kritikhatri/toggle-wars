#!/usr/bin/env bash
# Offline tests for the flagsmith-run-experiment skill, against tests/fake-flagsmith.
# Needs: bash, python3, jq. Usage: bash tests/run.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SKILL="$ROOT/flagsmith-run-experiment/scripts"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"
ln -s "$ROOT/tests/fake-flagsmith" "$WORK/bin/flagsmith"
chmod +x "$ROOT/tests/fake-flagsmith"
export PATH="$WORK/bin:$PATH"

PASS=0 FAIL=0 OUT="" CODE=0
run()  { OUT="$("$@" 2>&1)"; CODE=$?; }
ok()   { PASS=$((PASS+1)); printf '  ✓ %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); printf '  ✗ %s\n%s\n' "$1" "$(printf '%s\n' "$OUT" | sed 's/^/      | /')"; }
has()  { case "$OUT" in *"$2"*) ok "$1";; *) bad "$1 (expected: $2)";; esac; }
hasnt(){ case "$OUT" in *"$2"*) bad "$1 (did not expect: $2)";; *) ok "$1";; esac; }
code() { [ "$CODE" = "$2" ] && ok "$1" || bad "$1 (exit $CODE, expected $2)"; }

fresh() { # new fake Flagsmith + project folder
  export FAKE_DB="$WORK/db-$1.json"; rm -f "$FAKE_DB"
  unset FAKE_RESULTS FAKE_THROTTLE FAKE_OLD
  rm -rf "$WORK/proj" && mkdir -p "$WORK/proj" && cd "$WORK/proj" || exit 1
}

SETUP=(--flag first_screen --variant sample_looks --metric look_saved --metric look_built
       --hypothesis "Sample looks increase saves" --baseline 0.20 --min-lift 0.25 --daily-visitors 300)

# results payload: mkresults <file> <n per arm> <primary: ctrl% var% ctw lift lo hi> <guard: ctrl% var% ctw lift lo hi>
mkresults() {
  python3 - "$@" <<'PY'
import sys, json, re
f, n = sys.argv[1], int(sys.argv[2])
p, g = [float(x) for x in sys.argv[3:9]], [float(x) for x in sys.argv[9:15]]
nv = int(sys.argv[15]) if len(sys.argv) > 15 else n
state = open(".flagsmith/experiments/first_screen.env").read()
ids = [int(x) for x in re.findall(r"(\d+):[a-z_]+:(?:primary|guardrail)", state)]
def metric(mid, s):
    c, v, ctw, lift, lo, hi = s
    return {"metric_id": mid,
            "variants": {"control": {"n": n, "sum": round(n*c), "sum_squares": round(n*c)},
                         "sample_looks": {"n": nv, "sum": round(nv*v), "sum_squares": round(nv*v)}},
            "inference": {"sample_looks": None if ctw < 0 else {"lift": lift, "ci_low": lo, "ci_high": hi, "chance_to_win": ctw}}}
json.dump({"srm_p_value": None, "metrics": [metric(ids[0], p), metric(ids[1], g)]}, open(f, "w"))
PY
}

echo "setup.sh"
fresh setup
run "$SKILL/setup.sh" "${SETUP[@]}" --dry-run
has "dry run prints the sample-size plan" "~792 visitors per version (~1584 total) ≈ 5.3 days"
has "dry run changes nothing" "+ would create flag first_screen"
[ ! -d .flagsmith ] && ok "dry run writes no state" || bad "dry run wrote state"
run "$SKILL/setup.sh" "${SETUP[@]}"
code "refuses without a warehouse (exit 3)" 3
has "explains the missing warehouse" "Self-hosted: re-run with --create-warehouse"
run "$SKILL/setup.sh" "${SETUP[@]}" --create-warehouse
code "creates everything" 0
has "creates a keyed variant" "✓ added variant sample_looks"
has "creates the guardrail metric" "look_built"
has "experiment created, not started" "not serving traffic yet"
grep -q '^PLAN_N=792$' .flagsmith/experiments/first_screen.env && ok "saves the plan in state" || bad "plan not saved"
run "$SKILL/setup.sh" "${SETUP[@]}"
has "re-run reuses the flag" "✓ flag first_screen exists"
has "re-run reuses the experiment" "already exists (created)"
run "$SKILL/setup.sh" "${SETUP[@]/0.20/2}" --dry-run
code "rejects a baseline outside 0-1" 1
run "$SKILL/setup.sh" --flag x --variant control --metric m --hypothesis h
has "refuses 'control' as a variant key" "'control' is reserved"
run "$SKILL/setup.sh" "${SETUP[@]/0.25/0.10}" --dry-run
has "warns when the test would take weeks" "over two weeks"

echo "check-wiring.sh"
run "$SKILL/check-wiring.sh" first_screen "$ROOT/demo-app"
code "demo app is wired correctly" 0
has "finds the exposure call through a constant" "✓ exposure: first_screen read via an experiment call"
mkdir -p broken/src && cp "$ROOT/demo-app/package.json" broken/ && cp "$ROOT"/demo-app/src/*.js* broken/src/
sed -i.bak "s/saved: 'look_saved'/saved: 'Look_Saved'/; s/enableEvents: true,//" broken/src/flagsmith.js
sed -i.bak 's/useExperiment(FLAG)/useFlags([FLAG])[FLAG]/' broken/src/App.jsx
sed -i.bak 's#"@flagsmith/flagsmith": "^12.6.0"#"@flagsmith/flagsmith": "^11.2.0"#' broken/package.json
run "$SKILL/check-wiring.sh" first_screen broken
code "broken app fails the check" 1
has "catches a flag read without an exposure" "never read via getExperimentFlag/useExperiment"
has "catches events switched off" "the SDK will drop every event"
has "catches a wrong-case event name" "'Look_Saved' is: names are case-sensitive"
has "catches an SDK too old to send events" "11.2.0 is too old"

echo "start.sh"
run "$SKILL/start.sh" first_screen
code "refuses without approval (exit 2)" 2
has "says what would change" "APPROVAL NEEDED: start experiment"
run "$SKILL/start.sh" first_screen --confirm Production
code "refuses a wrong environment name" 2
run "$SKILL/start.sh" first_screen --confirm Staging
code "starts with approval" 0
has "verifies a live split" "Split check (40 sample visitors"
has "reminds the agent of the plan" "Planned: ~792 visitors per version"
run "$SKILL/start.sh" first_screen --confirm Staging
has "re-run is harmless" "already running"

echo "results.sh decisions"
R="$WORK/results.json"; export FAKE_RESULTS="$R"
mkresults "$R" 900 0.22 0.39 0.999 0.72 0.42 1.03  0.22 0.21 0.40 -0.03 -0.20 0.15
run "$SKILL/results.sh" first_screen; has "ROLL OUT when the rule is met" "DECISION: ROLL OUT sample_looks"
mkresults "$R" 900 0.22 0.39 0.999 0.72 0.42 1.03  0.22 0.13 0.001 -0.40 -0.55 -0.25
run "$SKILL/results.sh" first_screen; has "TRADE-OFF when a guardrail is hurt" "DECISION: TRADE-OFF"
hasnt "never rolls out on a trade-off" "ROLL OUT"
mkresults "$R" 300 0.22 0.39 0.999 0.72 0.42 1.03  0.22 0.13 0.001 -0.40 -0.55 -0.25
run "$SKILL/results.sh" first_screen; has "PROTECT USERS on early guardrail harm" "DECISION: PROTECT USERS. sample_looks on look_built"
mkresults "$R" 900 0.22 0.23 0.70 0.05 -0.10 0.20  0.22 0.22 0.50 0.0 -0.10 0.10
run "$SKILL/results.sh" first_screen; has "KEEP RUNNING when inconclusive" "Inconclusive: best is sample_looks at 70%"
mkresults "$R" 900 0.22 0.12 0.001 -0.45 -0.60 -0.30  0.22 0.22 0.50 0.0 -0.10 0.10
run "$SKILL/results.sh" first_screen; has "KEEP CONTROL when control clearly wins" "DECISION: KEEP CONTROL"
mkresults "$R" 30 0.22 0.39 -1 0 0 0  0.22 0.22 -1 0 0 0
run "$SKILL/results.sh" first_screen; has "KEEP RUNNING without enough data" "Not enough data yet"
mkresults "$R" 900 0.22 0.39 0.999 0.72 0.42 1.03  0.22 0.21 0.40 -0.03 -0.20 0.15  600
run "$SKILL/results.sh" first_screen; has "STOP on a broken traffic split" "DECISION: STOP"
FAKE_THROTTLE=1 run "$SKILL/results.sh" first_screen; has "explains the refresh limit instead of looping" "next refresh in 120 seconds"

echo "protect.sh"
mkresults "$R" 300 0.22 0.39 0.999 0.72 0.42 1.03  0.22 0.13 0.001 -0.40 -0.55 -0.25
run "$SKILL/protect.sh" first_screen
code "refuses without approval" 2
run "$SKILL/protect.sh" first_screen --confirm Staging
has "pauses with enrolment at 0%" "paused; enrolment 0%"
has "verifies everyone gets control" "✓ every sample visitor gets control"
has "prints the undo" "--resume --confirm"
run "$SKILL/protect.sh" first_screen --resume --confirm Staging
has "resume brings the split back" "running again at 100% enrolment"
run "$SKILL/protect.sh" first_screen --confirm Staging >/dev/null

echo "finish.sh"
mkresults "$R" 900 0.22 0.39 0.999 0.72 0.42 1.03  0.22 0.13 0.001 -0.40 -0.55 -0.25
run "$SKILL/finish.sh" first_screen --decision purple --confirm Staging
has "rejects an unknown variant" "Unknown variant 'purple'"
run "$SKILL/finish.sh" first_screen --decision sample_looks
code "refuses without approval" 2
run "$SKILL/finish.sh" first_screen --decision sample_looks --confirm Staging
code "finishes with approval (from paused)" 0
has "verifies the rollout" "✓ every sample visitor gets 'sample_looks'"
has "prints the undo" "--weight sample_looks=0"
REP=EXPERIMENT_REPORT-first_screen.md
[ -f "$REP" ] && ok "writes the experiment report" || bad "no report"
OUT="$(cat "$REP" 2>/dev/null)"
has "report records the plan" "~792 visitors per version"
has "report records the protection" "| Protected |"
has "report flags the human override" "⚠ Differs from the rule's recommendation"
run "$SKILL/finish.sh" first_screen --decision control --confirm Staging
has "can't finish twice" "already completed"

echo "older Flagsmith"
fresh old; export FAKE_OLD=1
"$SKILL/setup.sh" "${SETUP[@]}" --create-warehouse >/dev/null 2>&1
"$SKILL/start.sh" first_screen --confirm Staging >/dev/null 2>&1
run "$SKILL/finish.sh" first_screen --decision sample_looks --confirm Staging
has "detects a Flagsmith that ignored the rollout" "ignored the rollout decision"
has "doesn't claim success" "✗ expected all 'sample_looks'"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
