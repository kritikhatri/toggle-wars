# Experiment report: `first_screen`

| | |
|---|---|
| Environment | Demo2 |
| Experiment | #4 (http://localhost:8000/project/2/environment/dnVW6wEa36uWtUHqHVadYR/experiments/4) |
| Hypothesis | Showing sample looks increases the share of new visitors who save a look. |
| Versions | control `control` vs sample_looks |
| Metrics | look_saved (primary), look_built (guardrail) |
| Plan | ~792 visitors per version, ~5.3 days (baseline 0.20, minimum lift 0.25) |
| Decision rule (fixed at setup) | roll out at ≥95% chance to win on the primary metric, unless a guardrail is ≥90% likely worse |
| Started | 2026-11-29T12:24:10Z, approved for Demo2 |
| Finished | 2026-11-29T12:34:45Z, approved for Demo2 |

## Final results

```
(refreshed recently; next refresh in 50 seconds, showing latest results)
Experiment #4 · first_screen · Demo2 · running
as of 2026-11-29T12:30Z · traffic split: ok
look_saved [primary]: control 14.6% of 144 · sample_looks 37.1% of 159 → sample_looks +154.4% [+41.1%, +267.8%], 99.6% chance to win
look_built [guardrail]: control 14.6% of 144 · sample_looks 13.8% of 159 → sample_looks -5.1% [-57.8%, +47.6%], 42.4% chance to win
DECISION: ROLL OUT sample_looks. 99.6% chance to win on look_saved (rule ≥95%), no guardrail harmed. Ask the user before finishing.
```

## Decision

- **Rule recommended:** ROLL OUT sample_looks. 99.6% chance to win on look_saved (rule ≥95%), no guardrail harmed. Ask the user before finishing.
- **Human chose:** `sample_looks` (everyone gets 'sample_looks')
- Matches the rule's recommendation.
- **Check after rollout:** sample_looks=20

## Undo

- Before: `enabled=true value=control weights=sample_looks=0`
- Undo: `flagsmith flag update first_screen --weight sample_looks=0   (everyone back to control; the CLI asks to confirm)`

## Follow-up

Remove the losing code path, then archive the flag once no code reads it: `flagsmith feature update first_screen --archive`
