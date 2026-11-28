#!/usr/bin/env bash
# Create (or reuse) everything an A/B test needs, WITHOUT starting it:
# multivariate flag + keyed variants, occurrence metrics, experiment (status "created").
# Safe to re-run: existing pieces are reused, never overwritten.
#
# scripts/setup.sh --flag first_screen --control control \
#   --variant sample_looks --metric look_saved --metric look_built \
#   --hypothesis "Sample looks increase saves" [--name "..."] [--traffic 100] \
#   [--baseline 0.20 --min-lift 0.10 --daily-visitors 300] \
#   [--win 0.95] [--guard 0.90] [--create-warehouse] [--dry-run]
#
# --baseline/--min-lift/--daily-visitors: today's rate of the primary event, the
#   smallest relative improvement worth detecting (0.10 = +10%), and visitors per day.
#   Setup then says how many visitors and days the test needs.
# --variant KEY[=VALUE]   repeatable; value defaults to the key
# --metric EVENT[:down]   repeatable; first = primary goal, rest = guardrails
#                         (":down" when lower is better, e.g. errors)
. "$(dirname "$0")/_lib.sh"

FLAG="" CONTROL="control" NAME="" HYP="" TRAFFIC=100 WIN=0.95 GUARD=0.90 DRY=0 MKWH=0
BASE="" LIFT="" DAILY=""
VARIANTS=() METRICS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --flag) FLAG="$2"; shift 2;;
    --control) CONTROL="$2"; shift 2;;
    --variant) VARIANTS+=("$2"); shift 2;;
    --metric) METRICS+=("$2"); shift 2;;
    --name) NAME="$2"; shift 2;;
    --hypothesis) HYP="$2"; shift 2;;
    --traffic) TRAFFIC="$2"; shift 2;;
    --win) WIN="$2"; shift 2;;
    --guard) GUARD="$2"; shift 2;;
    --baseline) BASE="$2"; shift 2;;
    --min-lift) LIFT="$2"; shift 2;;
    --daily-visitors) DAILY="$2"; shift 2;;
    --create-warehouse) MKWH=1; shift;;
    --dry-run) DRY=1; shift;;
    *) die "Unknown option $1";;
  esac
done
[ -n "$FLAG" ] || die "--flag is required"
[ ${#VARIANTS[@]} -ge 1 ] || die "at least one --variant is required"
[ ${#METRICS[@]} -ge 1 ] || die "at least one --metric is required (first one is the primary goal)"
[ -n "$HYP" ] || die "--hypothesis is required: write it down before any data arrives"
[ -n "$NAME" ] || NAME="$FLAG: ${VARIANTS[*]%%=*} vs $CONTROL"
for v in "${VARIANTS[@]}"; do [ "${v%%=*}" != "control" ] || die "'control' is reserved for the flag's own value"; done

load_env
SHARE="$(awk -v n=${#VARIANTS[@]} 'BEGIN{printf "%.2f", 100/(n+1)}')"
note "Environment: $ENV_NAME ($ENV_KEY) · split: control + ${#VARIANTS[@]} variant(s) at $SHARE% each · traffic $TRAFFIC%"
[ $DRY -eq 1 ] && note "(dry run: nothing will be changed)"

# 0. Sample-size plan: visitors per version needed for an 80% chance of detecting
#    the minimum lift with the ≥95%-chance-to-win rule (one-sided z 1.645 + 0.842).
PLAN_N="" PLAN_DAYS=""
if [ -n "$BASE" ] && [ -n "$LIFT" ]; then
  awk -v p="$BASE" -v l="$LIFT" 'BEGIN{exit !(p>0 && p<1 && l>0)}' || die "--baseline must be between 0 and 1, --min-lift above 0 (0.10 = +10%)"
  PLAN_N="$(awk -v p="$BASE" -v l="$LIFT" 'BEGIN{d=p*l; n=12.37*p*(1-p)/(d*d); if(n<50)n=50; if(n<5/p)n=5/p; printf "%d", n+0.999}')"
  TOTAL="$(awk -v n="$PLAN_N" -v k=${#VARIANTS[@]} -v t="$TRAFFIC" 'BEGIN{printf "%d", n*(k+1)*100/t+0.999}')"
  if [ -n "$DAILY" ]; then
    PLAN_DAYS="$(awk -v tot="$TOTAL" -v d="$DAILY" 'BEGIN{x=tot/d; printf "%.1f", (x<1?1:x)}')"
    note "Plan: ~$PLAN_N visitors per version (~$TOTAL total) ≈ $PLAN_DAYS days at $DAILY/day, to detect a $(awk -v l="$LIFT" 'BEGIN{print l*100}')% lift on a $(awk -v p="$BASE" 'BEGIN{print p*100}')% baseline."
    awk -v x="$PLAN_DAYS" 'BEGIN{exit !(x>14)}' && note "⚠ That's over two weeks. Consider a bigger minimum lift, a busier page, or more traffic."
  else
    note "Plan: ~$PLAN_N visitors per version (~$TOTAL total) to detect a $(awk -v l="$LIFT" 'BEGIN{print l*100}')% lift. Add --daily-visitors to get days."
  fi
else
  note "Plan: skipped (pass --baseline and --min-lift to estimate how many visitors the test needs)."
fi

# 1. Warehouse: without one, SDK events have nowhere to go.
WH="$(fs api "$EP/warehouse-connections/" --jq 'length')" || die "Experimentation API unavailable: $(fs_error). Is EXPERIMENTATION_ENABLED on?"
if [ "$WH" = "0" ]; then
  if [ $MKWH -eq 1 ] && [ $DRY -eq 0 ]; then
    echo '{"warehouse_type":"postgres","config":{"source":"flagsmith_database"}}' \
      | fs api "$EP/warehouse-connections/" -X POST --input - >/dev/null || die "Could not create warehouse: $(fs_error)"
    note "✓ warehouse: events stored in Flagsmith's own database"
  else
    note "✗ warehouse: none connected. Cloud: enable the managed warehouse in the dashboard."
    note "  Self-hosted: re-run with --create-warehouse to store events in Flagsmith's database."
    [ $DRY -eq 1 ] || exit 3
  fi
else note "✓ warehouse: connected"; fi

# 2. Flag + keyed variants.
if FEAT="$(fs feature get "$FLAG" --jq '"\(.id)|\(.default_value)|" + ([.variants[]? | "\(.key // "")=\(.id)"] | join(","))')"; then
  FEATURE_ID="${FEAT%%|*}"; rest="${FEAT#*|}"; CUR_DEFAULT="${rest%%|*}"; EXISTING="${rest#*|}"
  note "✓ flag $FLAG exists (#$FEATURE_ID, control value '$CUR_DEFAULT')"
  CONTROL="$CUR_DEFAULT"
  case ",$EXISTING," in *",="*) die "flag $FLAG has a variant without a key, so it records no exposures. Fix: flagsmith feature variant update $FLAG <id> --key <key>";; esac
else
  EXISTING=""
  if [ $DRY -eq 1 ]; then note "+ would create flag $FLAG (value '$CONTROL', enabled)"; FEATURE_ID="?"
  else
    FEATURE_ID="$(fs feature create "$FLAG" --value "$CONTROL" --enabled --description "A/B test: $HYP" --jq '.id')" || die "Could not create flag: $(fs_error)"
    note "✓ created flag $FLAG (#$FEATURE_ID)"
  fi
fi
VAR_IDS=""
for v in "${VARIANTS[@]}"; do
  key="${v%%=*}"; val="${v#*=}"
  id="$(printf '%s' ",$EXISTING," | sed -n "s/.*,$key=\([0-9]*\),.*/\1/p")"
  if [ -z "$id" ]; then
    if [ $DRY -eq 1 ]; then note "+ would add variant $key (value '$val')"; id="?"
    else
      fs feature variant add "$FLAG" --value "$val" --key "$key" --weight 0 >/dev/null || die "Could not add variant $key: $(fs_error)"
      id="$(fs feature get "$FLAG" --jq ".variants[] | select(.key==\"$key\") | .id")"
      note "✓ added variant $key (#$id)"
    fi
  else note "✓ variant $key exists (#$id)"; fi
  VAR_IDS="$VAR_IDS${VAR_IDS:+,}$key=$id"
done

# 3. Metrics (occurrence = "did it at least once"), reused by event name.
ALL_METRICS="$(fs api "$EP/experiment-metrics/?page_size=100" --jq '.results[] | select(.aggregation=="occurrence") | "\(.definition.event)=\(.id)"')" || die "$(fs_error)"
MET_SPEC="" MET_JSON="" i=0
for m in "${METRICS[@]}"; do
  ev="${m%%:*}"; dir="up"; [ "$m" != "${m%:down}" ] && dir="down"
  if [ $i -eq 0 ]; then role=primary; exp=$([ $dir = up ] && echo increase || echo decrease)
  else role=guardrail; exp=$([ $dir = up ] && echo not_decrease || echo not_increase); fi
  id="$(printf '%s\n' "$ALL_METRICS" | sed -n "s/^$ev=\([0-9]*\)$/\1/p" | head -1)"
  if [ -z "$id" ]; then
    if [ $DRY -eq 1 ]; then note "+ would create metric $ev ($role, $dir is better)"; id="?"
    else
      id="$(printf '{"name":"%s","aggregation":"occurrence","direction":"%s","definition":{"version":1,"event":"%s"}}' "$ev" "$dir" "$ev" \
        | fs api "$EP/experiment-metrics/" -X POST --input - --jq '.id')" || die "Could not create metric $ev: $(fs_error)"
      note "✓ created metric $ev (#$id, $role)"
    fi
  else note "✓ metric $ev exists (#$id, $role)"; fi
  MET_SPEC="$MET_SPEC${MET_SPEC:+,}$id:$ev:$role"
  MET_JSON="$MET_JSON${MET_JSON:+,}{\"metric\":${id/\?/0},\"expected_direction\":\"$exp\"}"
  i=$((i+1))
done

# 4. Experiment (created, NOT started). Reuse an unfinished one for this flag.
EXP_ID=""
if [ "$FEATURE_ID" != "?" ]; then
  EXP_ID="$(fs api "$EP/experiments/?page_size=100" --jq ".results[] | select((.feature.id // .feature)==$FEATURE_ID and .status!=\"completed\") | \"\(.id):\(.status)\"" | head -1)" || die "$(fs_error)"
fi
if [ -n "$EXP_ID" ]; then
  note "✓ experiment #${EXP_ID%%:*} already exists (${EXP_ID#*:})"; EXP_ID="${EXP_ID%%:*}"
elif [ $DRY -eq 1 ]; then
  note "+ would create experiment '$NAME' (not started)"
else
  MV=""; for pair in ${VAR_IDS//,/ }; do MV="$MV${MV:+,}{\"multivariate_feature_option\":${pair#*=},\"percentage_allocation\":$SHARE}"; done
  esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
  BODY="{\"feature\":$FEATURE_ID,\"name\":\"$(esc "$NAME")\",\"hypothesis\":\"$(esc "$HYP")\",\"metrics\":[$MET_JSON],\"experiment_rollout\":{\"enabled\":true,\"rollout_percentage\":$TRAFFIC,\"feature_state_value\":{\"type\":\"string\",\"value\":\"$(esc "$CONTROL")\"},\"multivariate_feature_state_values\":[$MV]}}"
  EXP_ID="$(printf '%s' "$BODY" | fs api "$EP/experiments/" -X POST --input - --jq '.id')" || die "Could not create experiment: $(fs_error) $(fs_body)"
  note "✓ created experiment #$EXP_ID (status: created, not serving traffic yet)"
fi
[ $DRY -eq 1 ] && exit 0

# A new experiment (or another environment) starts a fresh state file; keep the old one.
OLD="$(state_file "$FLAG")"
if [ -f "$OLD" ] && ! grep -q "^EXPERIMENT_ID=$EXP_ID$" "$OLD" 2>/dev/null; then
  mv "$OLD" "${OLD%.env}.$(date -u +%Y%m%d%H%M%S).env"
  note "Archived the previous state file for $FLAG (older experiment or another environment)."
fi
save_state "$FLAG" <<EOF
STATE_ENV_KEY=$ENV_KEY
STATE_ENV_NAME="$ENV_NAME"
FLAG=$FLAG
CONTROL="$CONTROL"
FEATURE_ID=$FEATURE_ID
EXPERIMENT_ID=$EXP_ID
VARIANTS=$VAR_IDS
METRICS=$MET_SPEC
WIN=$WIN
GUARD=$GUARD
SHARE=$SHARE
TRAFFIC=$TRAFFIC
HYPOTHESIS="$(printf %s "$HYP" | tr -d '"$`\\')"
BASELINE=$BASE
MIN_LIFT=$LIFT
PLAN_N=$PLAN_N
PLAN_DAYS=$PLAN_DAYS
EOF
note "Decision rule saved: roll out a variant at ≥$(awk -v w=$WIN 'BEGIN{print w*100}')% chance to win on the primary metric, unless a guardrail is ≥$(awk -v g=$GUARD 'BEGIN{print g*100}')% likely worse."
note "State: $(state_file "$FLAG") · Next: wire the code, then scripts/check-wiring.sh $FLAG"