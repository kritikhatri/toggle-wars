#!/usr/bin/env bash
# Complete the experiment and decide what everyone gets from now on.
# Needs human approval: --confirm <environment name>.
# scripts/finish.sh <flag> --decision <variant-key|control|disable> --confirm "Production"
. "$(dirname "$0")/_lib.sh"
FLAG="${1:?usage: finish.sh <flag> --decision <variant|control|disable> --confirm <environment>}"; shift
DECISION="" CONFIRM=""
while [ $# -gt 0 ]; do case "$1" in --decision) DECISION="$2"; shift 2;; --confirm) CONFIRM="$2"; shift 2;; *) die "Unknown option $1";; esac; done
[ -n "$DECISION" ] || die "--decision is required (a variant key, control, or disable)"
load_state "$FLAG"

STATUS="$(fs api "$EP/experiments/$EXPERIMENT_ID/" --jq '.status')" || die "$(fs_error)"
[ "$STATUS" = "completed" ] && die "Experiment #$EXPERIMENT_ID is already completed."

case "$DECISION" in
  control) BODY='{"rollout_decision":"control"}'; WHAT="everyone gets control ('$CONTROL')"; EXPECT="control"
           ROLLBACK="nothing to undo: the flag serves its original value";;
  disable) BODY='{"rollout_decision":"disable"}'; WHAT="the flag is turned OFF for everyone"; EXPECT=""
           ROLLBACK="flagsmith flag enable $FLAG   (the CLI asks to confirm)";;
  *) VID="$(printf '%s' ",$VARIANTS," | sed -n "s/.*,$DECISION=\([0-9]*\),.*/\1/p")"
     [ -n "$VID" ] || die "Unknown variant '$DECISION'. Variants: ${VARIANTS//=[0-9]*/}"
     BODY="{\"rollout_decision\":\"variant\",\"rollout_variant\":$VID}"; WHAT="everyone gets '$DECISION'"; EXPECT="$DECISION"
     ROLLBACK="flagsmith flag update $FLAG --weight $DECISION=0   (everyone back to control; the CLI asks to confirm)";;
esac

require_confirm "$CONFIRM" "complete experiment #$EXPERIMENT_ID: $WHAT"

# Final numbers and the rule's recommendation, captured before the experiment closes.
FINAL="$("$(dirname "$0")/results.sh" "$FLAG" 2>&1 || true)"
RECOMMENDED="$(printf '%s\n' "$FINAL" | sed -n 's/^DECISION: //p' | head -1)"

# Snapshot before changing anything, so the change can be traced and undone.
SNAP="$(fs flag get "$FLAG" --jq '"enabled=\(.enabled) value=\(.value) weights=" + ([.variants[]? | "\(.key)=\(.weight)"] | join(","))')" || SNAP="unavailable"
printf '%s\n' "BEFORE_FINISH=\"$SNAP\"" "DECISION=$DECISION" "FINISHED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)" | save_state "$FLAG"

APPLIED="$(printf '%s' "$BODY" | fs api "$EP/experiments/$EXPERIMENT_ID/complete/" -X POST --input - --jq '.rollout_decision // "none"')" || die "Could not complete: $(fs_error) $(fs_body)"
note "✓ experiment #$EXPERIMENT_ID completed: $WHAT"
if [ "$APPLIED" = "none" ]; then
  # Flagsmith older than ~2.295 completes the experiment but ignores the rollout
  # decision and leaves the experiment's split override serving traffic.
  note "✗ This Flagsmith ($(fs api version/ --jq '.image_tag // "unknown"' 2>/dev/null || echo unknown)) ignored the rollout decision: visitors are still split."
  note "  Upgrade Flagsmith (docker compose pull && docker compose up -d), or apply the choice in the dashboard: remove the experiment's segment override on '$FLAG', then set the flag's value or weights."
fi
if [ "$DECISION" = "disable" ]; then
  note "Check: flag enabled = $(fs flag get "$FLAG" --jq '.enabled')"
else
  # Flag changes can take a few seconds to reach visitors (background task processor),
  # so re-check for up to ~30s before reporting a mismatch.
  for _ in 1 2 3 4 5 6; do
    SPLIT="$(sample_split "$FLAG" 20)"
    case "$SPLIT" in "$EXPECT=20"|"value:$CONTROL=20") break;; esac
    [ "$APPLIED" = "none" ] && break
    sleep 5
  done
  note "Check (20 sample visitors): $SPLIT"
  case "$SPLIT" in "$EXPECT=20"|"value:$CONTROL=20") note "✓ every sample visitor gets '$EXPECT'";; *) note "✗ expected all '$EXPECT'. Investigate before telling the user it's done.";; esac
fi
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
REPORT="EXPERIMENT_REPORT-$FLAG.md"
{
  echo "# Experiment report: \`$FLAG\`"
  echo
  echo "| | |"; echo "|---|---|"
  echo "| Environment | $ENV_NAME |"
  echo "| Experiment | #$EXPERIMENT_ID ($(dashboard_url "$EXPERIMENT_ID")) |"
  echo "| Hypothesis | ${HYPOTHESIS:-not recorded} |"
  echo "| Versions | control \`$CONTROL\` vs ${VARIANTS//=[0-9]*/} |"
  echo "| Metrics | $(printf '%s' "$METRICS" | sed -E 's/[0-9]+:([^:,]+):([a-z]+)/\1 (\2)/g; s/,/, /g') |"
  if [ -n "${PLAN_N:-}" ]; then
    echo "| Plan | ~$PLAN_N visitors per version${PLAN_DAYS:+, ~$PLAN_DAYS days} (baseline $BASELINE, minimum lift $MIN_LIFT) |"
  fi
  echo "| Decision rule (fixed at setup) | roll out at ≥$(awk -v w="$WIN" 'BEGIN{print w*100}')% chance to win on the primary metric, unless a guardrail is ≥$(awk -v g="$GUARD" 'BEGIN{print g*100}')% likely worse |"
  echo "| Started | ${STARTED_AT:-?}, approved for ${START_APPROVED_FOR:-?} |"
  [ -n "${PROTECTED_AT:-}" ] && echo "| Protected | $PROTECTED_AT: enrolment set to 0% after an early guardrail alarm${RESUMED_AT:+ (resumed $RESUMED_AT)} |"
  echo "| Finished | $NOW, approved for $ENV_NAME |"
  echo
  echo "## Final results"
  echo
  echo '```'
  printf '%s\n' "$FINAL"
  echo '```'
  echo
  echo "## Decision"
  echo
  echo "- **Rule recommended:** ${RECOMMENDED:-unavailable}"
  echo "- **Human chose:** \`$DECISION\` ($WHAT)"
  case "$RECOMMENDED" in
    "ROLL OUT $DECISION."*) echo "- Matches the rule's recommendation.";;
    "KEEP CONTROL."*|"PROTECT USERS."*) [ "$DECISION" = control ] && echo "- Matches the rule's recommendation." || echo "- ⚠ Differs from the rule's recommendation.";;
    *) echo "- ⚠ Differs from the rule's recommendation (the human overrode it).";;
  esac
  echo "- **Check after rollout:** ${SPLIT:-flag enabled = $(fs flag get "$FLAG" --jq '.enabled' 2>/dev/null || echo '?')}"
  echo
  echo "## Undo"
  echo
  echo "- Before: \`$SNAP\`"
  echo "- Undo: \`$ROLLBACK\`"
  echo
  echo "## Follow-up"
  echo
  echo "Remove the losing code path, then archive the flag once no code reads it: \`flagsmith feature update $FLAG --archive\`"
} > "$REPORT"
note "Report: $REPORT"
note "Before: $SNAP"
note "Undo: $ROLLBACK"
note "Follow-up: remove the losing code path, then archive the flag once no code reads it: flagsmith feature update $FLAG --archive"