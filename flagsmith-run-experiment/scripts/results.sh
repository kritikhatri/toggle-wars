#!/usr/bin/env bash
# Refresh and summarise results in a few lines, then apply the decision rule
# saved at setup. Read-only (a refresh only recomputes statistics).
# scripts/results.sh <flag> [--no-refresh]
. "$(dirname "$0")/_lib.sh"
FLAG="${1:?usage: results.sh <flag> [--no-refresh]}"
load_state "$FLAG"

BEFORE="$(fs api "$EP/experiments/$EXPERIMENT_ID/results/" --jq '.results.as_of // ""')" || die "$(fs_error)"
if [ "${2:-}" != "--no-refresh" ]; then
  if fs api "$EP/experiments/$EXPERIMENT_ID/results/refresh/" -X POST >/dev/null; then
    for _ in 1 2 3 4 5 6 7 8; do
      NOW="$(fs api "$EP/experiments/$EXPERIMENT_ID/results/" --jq '.results.as_of // ""')"
      [ "$NOW" != "$BEFORE" ] && [ -n "$NOW" ] && break; sleep 4
    done
  else
    wait="$(fs_body | { grep -oE '[0-9]+ seconds' || true; } | head -1)"
    [ -n "$wait" ] && note "(refreshed recently; next refresh in $wait, showing latest results)" || note "(refresh failed: $(fs_error) $(fs_body))"
  fi
fi

META="{"; for m in ${METRICS//,/ }; do IFS=: read -r id ev role <<<"$m"; META="$META\"$id\":{\"name\":\"$ev\",\"role\":\"$role\"},"; done; META="${META%,}}"
VARS="["; for p in ${VARIANTS//,/ }; do VARS="$VARS\"${p%%=*}\","; done; VARS="${VARS%,}]"

read -r -d '' PROG <<JQ || true
def p1: (. * 1000 | round) / 10 | tostring;
def sgn: (if . >= 0 then "+" else "" end) + (. | p1) + "%";
"$FLAG" as \$flag | $META as \$meta | $VARS as \$vars | $WIN as \$win | $GUARD as \$guard | ${SHARE:-50} as \$share | ${PLAN_N:-0} as \$plan |
if (.results.payload // null) == null then "No results yet: no visitors have been exposed, or the first computation is still running."
else .results as \$r | \$r.payload as \$p |
  [ \$p.metrics[] | . as \$m | (\$meta[\$m.metric_id|tostring] // {name: "metric \(\$m.metric_id)", role: "guardrail"}) as \$i |
    {name: \$i.name, role: \$i.role, v: \$m.variants, inf: (\$m.inference // {})} ] as \$ms |
  (\$ms | map(select(.role=="primary")) | .[0]) as \$prim |
  ( \$prim.v as \$n | ([\$n[]?.n] | add // 0) as \$tot |
    if \$p.srm_p_value != null then \$p.srm_p_value < 0.001
    elif \$tot < 100 then null
    else ([ \$vars[] | . as \$k | (\$share / 100) as \$q |
           select((((\$n[\$k].n // 0) - \$tot * \$q) / ((\$tot * \$q * (1 - \$q)) | sqrt) | fabs) > 3.29) ] | length > 0) end ) as \$srm_bad |
  ( "as of \(\$r.as_of[0:16])Z · traffic split: " +
      (if \$srm_bad == null then "too few visitors to check" elif \$srm_bad then "BROKEN (sample ratio mismatch)" else "ok" end) ),
  ( \$ms[] | . as \$x | "\(.name) [\(.role)]: " +
      ( ["control"] + \$vars | map(. as \$k | \$x.v[\$k] as \$s |
          if \$s == null then "\(\$k) –" else "\(\$k) \((\$s.sum / \$s.n) | p1)% of \(\$s.n)" end) | join(" · ") ) +
      ( \$vars | map(. as \$k | \$x.inf[\$k] as \$f |
          if \$f == null then " → \(\$k): not enough data"
          else " → \(\$k) \(\$f.lift | sgn) [\(\$f.ci_low | sgn), \(\$f.ci_high | sgn)], \(\$f.chance_to_win | p1)% chance to win" end) | join("") ) ),
  ( (\$vars | map(. as \$k | {k: \$k, ctw: (\$prim.inf[\$k].chance_to_win // null)})) as \$c |
    if \$srm_bad == true then
      "DECISION: STOP. Traffic is not split as configured, so results can't be trusted. Check caching or identity handling before deciding anything."
    elif (\$plan > 0) and (([\$prim.v[]?.n] | min // 0) < \$plan) and
         ([ \$ms[] | select(.role=="guardrail") | . as \$g | \$vars[] | select((\$g.inf[.].chance_to_win // 1) <= 0.01) ] | length > 0) then
      ([ \$ms[] | select(.role=="guardrail") | . as \$g | \$vars[] | select((\$g.inf[.].chance_to_win // 1) <= 0.01) | "\(.) on \(\$g.name)" ] | unique | join(", ")) as \$harm |
      "DECISION: PROTECT USERS. \(\$harm) is ≥99% likely worse after only \([\$prim.v[]?.n] | min) of the ~\(\$plan) planned visitors per version. Ask the user whether to stop exposing people to it: scripts/protect.sh \(\$flag)."
    elif ([ \$c[] | select(.ctw == null) ] | length > 0) then
      "DECISION: KEEP RUNNING. Not enough data yet (Flagsmith needs ≥50 visitors and ≥5 conversions per version)."
    else (\$c | max_by(.ctw)) as \$b |
      [ \$ms[] | select(.role=="guardrail") | select((.inf[\$b.k].chance_to_win // 1) <= (1 - \$guard)) | .name ] as \$hurt |
      if \$b.ctw >= \$win and (\$hurt | length) == 0 then
        "DECISION: ROLL OUT \(\$b.k). \(\$b.ctw | p1)% chance to win on \(\$prim.name) (rule ≥\(\$win * 100)%), no guardrail harmed. Ask the user before finishing."
      elif \$b.ctw >= \$win then
        "DECISION: TRADE-OFF. \(\$b.k) wins on \(\$prim.name) (\(\$b.ctw | p1)%) but is likely worse on \(\$hurt | join(", ")). A human must choose; do not roll out automatically."
      elif ([ \$c[] | select(.ctw > 1 - \$win) ] | length == 0) then
        "DECISION: KEEP CONTROL. Control beats every variant on \(\$prim.name) with ≥\(\$win * 100)% certainty."
      else
        "DECISION: KEEP RUNNING. Inconclusive: best is \(\$b.k) at \(\$b.ctw | p1)% chance to win (needs ≥\(\$win * 100)%). Don't call a winner from this."
      end
    end )
end
JQ

note "Experiment #$EXPERIMENT_ID · $FLAG · $ENV_NAME · $(fs api "$EP/experiments/$EXPERIMENT_ID/" --jq '.status')"
fs api "$EP/experiments/$EXPERIMENT_ID/results/" --jq "$PROG" || die "$(fs_error)"; echo
