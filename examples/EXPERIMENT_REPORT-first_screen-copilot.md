# Experiment report: `first_screen`

| | |
|---|---|
| Environment | Demo |
| Experiment | #3 (http://localhost:8000/project/2/environment/K3QxxwUL5RibdJTYWnRpvr/experiments/3) |
| Hypothesis | Showing sample looks increases the share of new visitors who save a look. |
| Versions | control `control` vs sample_looks |
| Metrics | look_saved (primary), look_built (guardrail) |
| Plan | ~792 visitors per version, ~5.3 days (baseline 0.20, minimum lift 0.25) |
| Decision rule (fixed at setup) | roll out at ≥95% chance to win on the primary metric, unless a guardrail is ≥90% likely worse |
| Started | 2026-11-28T09:39:12Z, approved for Demo |
| Finished | 2026-11-28T09:47:08Z, approved for Demo |

## Final results

```
(refreshed recently; next refresh in 272 seconds, showing latest results)
Experiment #3 · first_screen · Demo · running
as of 2026-11-28T09:46Z · traffic split: ok
look_saved [primary]: control 21.4% of 810 · sample_looks 39.9% of 790 → sample_looks +86.7% [+57.3%, +116.1%], 100% chance to win
look_built [guardrail]: control 21.4% of 810 · sample_looks 14.3% of 790 → sample_looks -33% [-47.5%, -18.6%], 0% chance to win
DECISION: TRADE-OFF. sample_looks wins on look_saved (100%) but is likely worse on look_built. A human must choose; do not roll out automatically.
```

## Decision

- **Rule recommended:** TRADE-OFF. sample_looks wins on look_saved (100%) but is likely worse on look_built. A human must choose; do not roll out automatically.
- **Human chose:** `control` (everyone gets control ('control'))
- ⚠ Differs from the rule's recommendation (the human overrode it).
- **Check after rollout:** control=20

## Undo

- Before: `enabled=true value=control weights=sample_looks=0`
- Undo: `nothing to undo: the flag serves its original value`

## Follow-up

Remove the losing code path, then archive the flag once no code reads it: `flagsmith feature update first_screen --archive`
