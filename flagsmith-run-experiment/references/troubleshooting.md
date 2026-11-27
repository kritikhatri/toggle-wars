# Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Results stay "not enough data", exposures 0 | A variant has no key | `flagsmith feature variant update <flag> <id> --key <key>` (setup.sh refuses unkeyed variants) |
| Exposures 0 | User not identified before the flag is read, or flag read with `getValue`/`useFlags` | Identify first, and read through `getExperimentFlag`/`useExperiment` |
| Exposures 0 in short scripts or serverless | Process exits before events flush | `await flagsmith.flushEvents()` / `close()` before exit |
| Conversions 0 but exposures fine | Event name differs from the metric (case-sensitive), or a different identifier was used | `scripts/check-wiring.sh <flag>`; use the same ID for flag and event |
| Events missing on self-hosted | SDK still sends events to Flagsmith Cloud | Set the events URL to `<host>/api/` |
| `This environment does not store events in Flagsmith` (404) | No warehouse on self-hosted | `scripts/setup.sh ... --create-warehouse` |
| `An active experiment already exists for this feature` | One unfinished experiment per flag | setup.sh reuses it. Finish it first to run a new one |
| `refreshed recently; next refresh in N seconds` | Results refresh at most every 5 minutes | Wait; don't loop |
| `DECISION: STOP … not split as configured` | Sample ratio mismatch: caching, bots, or IDs changing between requests | Fix assignment before trusting results |
| Plan says the test needs weeks | Minimum lift too small for the traffic | Test a bigger change, a busier page, or accept a longer run |
| CLI command "succeeds" but nothing changed | The npm wrapper of CLI 2.0.0 exits 0 on errors | The scripts check stderr too. Prefer the brew/curl install |
| `OS keychain unavailable` (Linux/CI) | No keychain for `flagsmith login` | Set `FLAGSMITH_API_KEY_<host>_<port>` (or `FLAGSMITH_API_KEY`) to an admin/master API key |