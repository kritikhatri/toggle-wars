#!/usr/bin/env bash
# Static check that the code will actually feed the experiment. No network.
# scripts/check-wiring.sh <flag> [source dir, default .]
. "$(dirname "$0")/_lib.sh"
FLAG="${1:?usage: check-wiring.sh <flag> [dir]}"; DIR="${2:-.}"
f="$(state_file "$FLAG")"; [ -f "$f" ] || die "Run scripts/setup.sh first."
# shellcheck disable=SC1090
. "$f"

EXCL=(--exclude-dir=node_modules --exclude-dir=.git --exclude-dir=dist --exclude-dir=build --exclude-dir=.next --exclude-dir=.venv --exclude-dir=venv --exclude-dir=.flagsmith)
INCL=(--include=*.js --include=*.jsx --include=*.ts --include=*.tsx --include=*.mjs --include=*.cjs --include=*.py --include=*.go --include=*.java --include=*.kt --include=*.dart --include=*.rb --include=*.vue --include=*.svelte)
hits() { { grep -rlF "${EXCL[@]}" "${INCL[@]}" -- "$1" "$DIR" 2>/dev/null || true; } | head -3 | paste -sd, - ; }
FAIL=0
ok()  { echo "✓ $*"; }
bad() { echo "✗ $*"; FAIL=1; }

# Flag read through an experiment-aware call (records the exposure). Accepts the
# literal name or a constant holding it (e.g. const FLAG = 'first_screen').
CALLS="getExperimentFlag|useExperiment|get_experiment_flag|GetExperimentFlag|trackExposureEvent|track_exposure_event"
CONSTS="$({ grep -rhoE "${EXCL[@]}" "${INCL[@]}" "[A-Za-z_][A-Za-z0-9_]*[[:space:]]*[:=][[:space:]]*['\"]${FLAG}['\"]" "$DIR" 2>/dev/null || true; } | sed -E 's/[[:space:]]*[:=].*//' | sort -u | paste -sd'|' -)"
ARG="['\"]${FLAG}['\"]"; [ -n "$CONSTS" ] && ARG="($ARG|($CONSTS)[^A-Za-z0-9_])"
EXPO="$({ grep -rnE "${EXCL[@]}" "${INCL[@]}" "($CALLS)\([[:space:]]*$ARG" "$DIR" 2>/dev/null || true; } | head -2 | cut -d: -f1,2 | paste -sd, -)"
if [ -n "$EXPO" ]; then ok "exposure: $FLAG read via an experiment call ($EXPO)"
elif [ -n "$(hits "$FLAG")" ]; then bad "exposure: $FLAG is referenced in $(hits "$FLAG") but never read via getExperimentFlag/useExperiment, so no exposures are recorded"
else bad "exposure: $FLAG is not referenced in the code"; fi

# Events enabled in the SDK.
if [ -n "$({ grep -rlE "${EXCL[@]}" "${INCL[@]}" "enableEvents|enable_events|WithEvents|EnableEvents" "$DIR" 2>/dev/null || true; } | head -1)" ]; then ok "events: SDK events are enabled"
else bad "events: no enableEvents/enable_events found; the SDK will drop every event"; fi

# Every metric event is tracked with the exact, case-sensitive name.
for m in ${METRICS//,/ }; do
  ev="$(echo "$m" | cut -d: -f2)"
  where="$({ grep -rlE "${EXCL[@]}" "${INCL[@]}" "['\"\`]${ev}['\"\`]" "$DIR" 2>/dev/null || true; } | head -2 | paste -sd, -)"
  if [ -n "$where" ]; then ok "metric event '$ev' tracked ($where)"
  else
    near="$({ grep -rhoiE "${EXCL[@]}" "${INCL[@]}" "['\"]${ev}['\"]" "$DIR" 2>/dev/null || true; } | head -1)"
    [ -n "$near" ] && bad "metric event '$ev' not found, but $near is: names are case-sensitive" || bad "metric event '$ev' is never tracked"
  fi
done

# SDK versions that can send events.
need() { # file, package regex, min version, label
  [ -f "$1" ] || return 0
  local v; v="$({ grep -oE "\"?$2\"?[[:space:]]*[:=><~^ ]*[[:space:]]*\"?[~^>=]*[0-9]+\.[0-9]+(\.[0-9]+)?" "$1" || true; } | { grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?$' || true; } | head -1)"
  [ -n "$v" ] || return 0
  if awk -v a="$v" -v b="$3" 'BEGIN{split(a,x,".");split(b,y,".");for(i=1;i<=3;i++){if(x[i]+0>y[i]+0)exit 0;if(x[i]+0<y[i]+0)exit 1}exit 0}'; then ok "sdk: $4 $v (needs ≥$3)"
  else bad "sdk: $4 $v is too old to send events; upgrade to ≥$3"; fi
}
need "$DIR/package.json" "@flagsmith/flagsmith" 12.4.0 "@flagsmith/flagsmith"
need "$DIR/package.json" "@flagsmith/nodejs" 9.1.0 "@flagsmith/nodejs"
grep -q '"flagsmith-nodejs"' "$DIR/package.json" 2>/dev/null && bad "sdk: flagsmith-nodejs cannot send events; switch to @flagsmith/nodejs ≥9.1.0"
need "$DIR/requirements.txt" "flagsmith" 6.3.0 "flagsmith (python)"
need "$DIR/pyproject.toml" "flagsmith" 6.3.0 "flagsmith (python)"

[ $FAIL -eq 0 ] && echo "Wiring looks right. Next: get approval, then scripts/start.sh $FLAG --confirm <environment>" || exit 1
