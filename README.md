# flagsmith-run-experiment

An [Agent Skill](https://agentskills.io/specification) that takes a coding agent through **a whole Flagsmith A/B test with the Flagsmith CLI**: plan the sample size → create the flag, variants, metrics and experiment → check the code wiring → start (with approval) → read results against a rule fixed in advance → roll the winner out to everyone (with approval) → write an experiment report, with an undo always ready.

Built for **Toggle Wars** (WeMakeDevs × Flagsmith), Track 04: Flagsmith Agent Skills.
It implements the track's idea *"Prove it works: set up an experiment and roll the winner out to everyone"*, and goes further.

**Demo video:** _add link_

## The problem

A coding agent can create a feature flag in one command. Running an experiment **correctly** is much harder, and most mistakes are silent: nothing crashes, the data is just wrong.

- A variant without a key records **zero exposures**, and nothing warns you.
- The code sends `Look_Saved` while the metric is `look_saved`, so no conversions are counted.
- The SDK has events switched off, or is too old to send them.
- The test is far too small to ever detect the change, so it runs for days and proves nothing.
- Someone "calls the winner" at 70% chance to win and ships noise.
- An agent changes what real users see without anyone saying yes.

This skill makes the agent do the **whole job** and catch every one of these.

## What the agent does

| Step | Script | Changes what users see? |
|---|---|---|
| **Plan** how many visitors and days the test needs, then create the flag, keyed variants, metrics and experiment. `--dry-run` first; safe to re-run | `setup.sh` | No: experiment created, not started |
| **Check the code** feeds the experiment: exposure call, events on, exact event names, SDK version | `check-wiring.sh` | No (offline scan) |
| **Start** the test, then check the live split on 40 sample visitors | `start.sh` | **Yes, needs `--confirm <env name>`** |
| **Read results** in plain English and apply the decision rule (guardrails and broken-split check included) | `results.sh` | No |
| **Finish**: roll out the chosen version, save a snapshot, verify, print the undo, write `EXPERIMENT_REPORT-<flag>.md` | `finish.sh` | **Yes, needs `--confirm <env name>`** |

### Decisions it can reach

| Decision | When |
|---|---|
| `KEEP RUNNING` | not enough data, or best version under the win threshold |
| `ROLL OUT <variant>` | ≥95% chance to win and no guardrail harmed |
| `TRADE-OFF` | wins the main goal but likely hurts a guardrail, so **a human must choose** |
| `KEEP CONTROL` | the original clearly beats every variant |
| `STOP` | traffic split is broken, so results can't be trusted |

## What makes it different

- **Sample-size planner.** Before anything is built: *"~792 visitors per version ≈ 5.3 days at 300/day."* It warns when a test would take weeks, so the agent doesn't run tests that can't prove anything.
- **Wiring checker.** Catches the silent mistakes in the app's code before real traffic is spent.
- **Experiment report.** Every finished test leaves `EXPERIMENT_REPORT-<flag>.md` in the repo: hypothesis, plan, rule, final numbers, what the rule recommended vs what the human chose, approval times, and the undo. A permanent audit trail.
- **Fills a Flagsmith gap.** Flagsmith's built-in sample-ratio check is skipped during experiments (a TODO in its source), so the skill runs its own split check from the visitor counts.

## Safety around production

- **Two human gates.** `start.sh` and `finish.sh` refuse to act unless `--confirm` exactly matches the environment name. Without it they only print `APPROVAL NEEDED` and what would change, so the agent must stop and ask. A wrong name (e.g. "Production" when bound to "Staging") is refused too.
- **The decision rule is fixed at setup** (default: ≥95% chance to win on the primary metric, and no guardrail ≥90% likely worse). The agent can't move the goalposts after seeing data.
- **Undo is always printed**, and the flag's state before the change is saved.
- **Read-only checks:** split checks use `flagsmith eval` with throwaway identities, so no fake users are stored.
- **Never prints or stores API keys.** Fails loudly on CLI errors, including a bug found while building this: the CLI 2.0.0 npm wrapper exits 0 even when a command fails, so the scripts also check stderr.

## Token efficiency

- The agent never reads raw API JSON. Every CLI call uses `--jq` and prints a few lines.
- IDs live in a small state file (`.flagsmith/experiments/<flag>.env`), so later steps, often days later in a new session, need no lookups.
- SDK snippets and troubleshooting live in `references/`, loaded only when needed.

| What the agent reads | ≈ tokens |
|---|---|
| `SKILL.md` (loaded once) | _measure: `wc -c flagsmith-run-experiment/SKILL.md` ÷ 4_ |
| `setup.sh` (dry run + real run) | ≈ 330 |
| `check-wiring.sh` | ≈ 115 |
| `start.sh` (approval prompt + start) | ≈ 135 |
| `results.sh` (each check) | ≈ 125 |
| `finish.sh` (approval prompt + finish) | ≈ 170 |
| **Agent session total for the demo run** | _record from Claude Code and add here_ |

Reading results by hand means fetching raw experiment and results JSON (≈570 tokens, measured) and working out rates, the split check and the decision in the agent's own reasoning. `results.sh` returns all of it, already decided, in ≈125 tokens.

## Install

```bash
# Claude Code: project-level (or ~/.claude/skills/ for all projects)
mkdir -p .claude/skills && cp -r flagsmith-run-experiment .claude/skills/
```

Needs `bash` and the Flagsmith CLI v2+ (`brew install Flagsmith/tap/flagsmith`), authenticated (`flagsmith login`, or an admin API key in `FLAGSMITH_API_KEY`) and a folder bound with `flagsmith init`.

Then ask your agent something like:
> *"A/B test whether showing sample outfits on the first screen gets more new users to save a look."*

## Tested against

Self-hosted Flagsmith (Docker, Experimentation enabled, Flagsmith-database warehouse) with Flagsmith CLI 2.0.0 and `@flagsmith/flagsmith` 12.6.0, on macOS and Linux. Covered: a full run from plan to completed rollout and report, plus failure cases: missing warehouse, wrong-case event name, events off, old SDK, unkeyed variant, missing or wrong approval, refresh throttling, inconclusive results, and a guardrail trade-off.

## Repo layout

```
flagsmith-run-experiment/   ← the skill (copy this folder into your agent's skills)
├── SKILL.md
├── scripts/      setup.sh · check-wiring.sh · start.sh · results.sh · finish.sh · _lib.sh
└── references/   sdk-wiring.md · troubleshooting.md
demo-app/                   ← FitCheck, the React app used in the demo (added separately)
```

## License

BSD-3-Clause