#!/usr/bin/env bash
# Start serving the experiment. Needs human approval: --confirm <environment name>.
# Starting locks the flag's values and begins splitting real traffic.
# scripts/start.sh <flag> --confirm "Production"
. "$(dirname "$0")/_lib.sh"
FLAG="${1:?usage: start.sh <flag> --confirm <environment>}"; shift
CONFIRM=""; [ "${1:-}" = "--confirm" ] && CONFIRM="${2:-}"
load_state "$FLAG"

STATUS="$(fs api "$EP/experiments/$EXPERIMENT_ID/" --jq '.status')" || die "$(fs_error)"
case "$STATUS" in
  running) note "Experiment #$EXPERIMENT_ID is already running."; exit 0;;
  completed) die "Experiment #$EXPERIMENT_ID is completed. Run setup.sh again to create a new one.";;
esac

require_confirm "$CONFIRM" "start experiment #$EXPERIMENT_ID on '$FLAG' (control '$CONTROL' vs ${VARIANTS//=[0-9]*/}); its values lock and real visitors are split"

fs api "$EP/experiments/$EXPERIMENT_ID/start/" -X POST >/dev/null || die "Could not start: $(fs_error) $(fs_body)"
printf '%s\n' "STARTED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)" "START_APPROVED_FOR=\"$ENV_NAME\"" | save_state "$FLAG"
note "✓ experiment #$EXPERIMENT_ID is running in $ENV_NAME"
note "Split check (40 sample visitors, nothing stored): $(sample_split "$FLAG" 40)"
note "Dashboard: $(dashboard_url "$EXPERIMENT_ID")"
[ -n "${PLAN_N:-}" ] && note "Planned: ~$PLAN_N visitors per version${PLAN_DAYS:+ (~$PLAN_DAYS days)}. Don't call a winner before then unless results.sh says so."
note "Next: let traffic arrive, then scripts/results.sh $FLAG"