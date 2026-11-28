# Experiment report: `first_screen`

| | |
|---|---|
| Environment | Staging |
| Experiment | #2 (http://localhost:8000/project/2/environment/gPqQpueK24CuLZxZkUrfbt/experiments/2) |
| Hypothesis | Showing sample looks increases the share of new visitors who save a look |
| Versions | control `control` vs sample_looks |
| Metrics | look_saved (primary), look_built (guardrail) |
| Plan | ~792 visitors per version, ~5.3 days (baseline 0.20, minimum lift 0.25) |
| Decision rule (fixed at setup) | roll out at ≥95% chance to win on the primary metric, unless a guardrail is ≥90% likely worse |
| Started | 2026-11-28T08:49:50Z, approved for Staging |
| Finished | 2026-11-28T09:06:52Z, approved for Staging |

## Final results

```
(refreshed recently; next refresh in 254 seconds, showing latest results)
Experiment #2 · first_screen · Staging · running
as of 2026-11-28T09:06Z · traffic split: ok
look_saved [primary]: control 22.6% of 606 · sample_looks 39% of 595 → sample_looks +72.5% [+41.7%, +103.3%], 100% chance to win
look_built [guardrail]: control 22.6% of 606 · sample_looks 13.4% of 595 → sample_looks -40.5% [-55.5%, -25.6%], 0% chance to win
DECISION: TRADE-OFF. sample_looks wins on look_saved (100%) but is likely worse on look_built. A human must choose; do not roll out automatically.
```

## Decision

- **Rule recommended:** TRADE-OFF. sample_looks wins on look_saved (100%) but is likely worse on look_built. A human must choose; do not roll out automatically.
- **Human chose:** `sample_looks` (everyone gets 'sample_looks')
- ⚠ Differs from the rule's recommendation (the human overrode it).
- **Check after rollout:** control=14, sample_looks=6

## Undo

- Before: `enabled=true value=control weights=sample_looks=0`
- Undo: `flagsmith flag update first_screen --weight sample_looks=0   (everyone back to control; the CLI asks to confirm)`

## Follow-up

Remove the losing code path, then archive the flag once no code reads it: `flagsmith feature update first_screen --archive`
