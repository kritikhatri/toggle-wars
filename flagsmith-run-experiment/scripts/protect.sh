#!/usr/bin/env bash
# Stop exposing visitors to the test without ending it: enrolment goes to 0%,
# so everyone gets control, and the experiment is paused. Data so far is kept.
# Needs human approval: --confirm <environment name>.
# scripts/protect.sh <flag> --confirm "Production"            (protect)
# scripts/protect.sh <flag> --resume --confirm "Production"   (undo: serve the test again)
. "$(dirname "$0")/_lib.sh"
FLAG="${1:?usage: protect.sh <flag> [--resume] --confirm <environment>}"; shift
RESUME=0 CONFIRM=""
while [ $# -gt 0 ]; do case "$1" in --resume) RESUME=1; shift;; --confirm) CONFIRM="$2"; shift 2;; *) die "Unknown option $1";; esac; done
load_state "$FLAG"

STATUS="$(fs api "$EP/experiments/$EXPERIMENT_ID/" --jq '.status')" || die "$(fs_error)"
[ "$STATUS" = "completed" ] && die "Experiment #$EXPERIMENT_ID is already completed."
[ "$STATUS" = "created" ] && die "Experiment #$EXPERIMENT_ID hasn't started; nothing to protect."

rollout() { # percentage
  local mv="" pair
  for pair in ${VARIANTS//,/ }; do mv="$mv${mv:+,}{\"multivariate_feature_option\":${pair#*=},\"percentage_allocation\":${SHARE:-50}}"; done
  printf '{"enabled":true,"rollout_percentage":%s,"feature_state_value":{"type":"string","value":"%s"},"multivariate_feature_state_values":[%s]}' \
    "$1" "$(printf '%s' "$CONTROL" | sed 's/\\/\\\\/g; s/"/\\"/g')" "$mv" \
    | fs api "$EP/experiments/$EXPERIMENT_ID/rollout/" -X PATCH --input - >/dev/null
}

if [ $RESUME -eq 0 ]; then
  [ "$STATUS" = "paused" ] && { note "Experiment #$EXPERIMENT_ID is already paused (protected)."; exit 0; }
  require_confirm "$CONFIRM" "stop experiment #$EXPERIMENT_ID from serving ${VARIANTS//=[0-9]*/}: everyone gets control ('$CONTROL') and the test pauses (data so far is kept)"
  rollout 0 || die "Could not set enrolment to 0%: $(fs_error) $(fs_body)"
  fs api "$EP/experiments/$EXPERIMENT_ID/pause/" -X POST >/dev/null || die "Enrolment is 0% but pausing failed: $(fs_error)"
  printf '%s\n' "PROTECTED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)" | save_state "$FLAG"
  note "✓ experiment #$EXPERIMENT_ID paused; enrolment 0%"
  EXPECT="control"
else
  [ "$STATUS" = "running" ] && { note "Experiment #$EXPERIMENT_ID is already running."; exit 0; }
  require_confirm "$CONFIRM" "resume experiment #$EXPERIMENT_ID: ${TRAFFIC:-100}% of visitors are split again"
  rollout "${TRAFFIC:-100}" || die "Could not restore enrolment: $(fs_error) $(fs_body)"
  fs api "$EP/experiments/$EXPERIMENT_ID/start/" -X POST >/dev/null || die "Enrolment restored but resuming failed: $(fs_error)"
  printf '%s\n' "RESUMED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)" | save_state "$FLAG"
  note "✓ experiment #$EXPERIMENT_ID running again at ${TRAFFIC:-100}% enrolment"
  EXPECT=""
fi

for _ in 1 2 3 4 5 6; do
  SPLIT="$(sample_split "$FLAG" 20)"
  [ -z "$EXPECT" ] && break
  case "$SPLIT" in "control=20"|"value:$CONTROL=20") break;; esac
  sleep 5
done
note "Check (20 sample visitors): $SPLIT"
if [ -n "$EXPECT" ]; then
  case "$SPLIT" in "control=20"|"value:$CONTROL=20") note "✓ every sample visitor gets control";; *) note "✗ some visitors still get the variant. Investigate before telling the user they're protected.";; esac
  note "Undo: scripts/protect.sh $FLAG --resume --confirm \"$ENV_NAME\""
  note "Next: decide with the user: end it (scripts/finish.sh $FLAG --decision control) or fix the variant and resume."
fi