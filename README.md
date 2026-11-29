# flagsmith-run-experiment

![tests](https://github.com/kritikhatri/toggle-wars/actions/workflows/test.yml/badge.svg)

An [Agent Skill](https://agentskills.io/specification) that takes a coding agent through **a whole Flagsmith A/B test with the Flagsmith CLI**: plan the sample size → create the flag, variants, metrics and experiment → check the code wiring → start (with approval) → watch for early harm → read results against a rule fixed in advance → roll the winner out to everyone (with approval) → write an experiment report, with an undo always ready.

Built for **Toggle Wars** (WeMakeDevs × Flagsmith), Track 04: Flagsmith Agent Skills.
It implements the track's idea *"Prove it works: set up an experiment and roll the winner out to everyone"*, and adds "Put out the fire" on top.

**Demo video:** 
https://youtu.be/pku3IA2kcCo
### What to watch in the demo (no audio)

| Time | What happens |
|---|---|
| 0:00 | Title |
| 0:04 | Copilot loads the skill, plans the sample size (792 per version, ~5 days), creates the flag, keyed variants and metrics, runs the offline wiring check, then **stops for approval** before starting |
| 2:29 | The simulator sends traffic, and visitors are enrolled and split. Copilot checks the results and says **KEEP RUNNING** instead of calling it early |
| 3:24 | Final check: `look_saved` 14.6% → 37.1% (+154%, 99.6% chance to win), guardrail `look_built` shows no harm. After approval, Copilot completes the experiment, verifies the rollout (20/20), gives the undo command and writes the report |
| 4:23 | Summary |

Found while building this: [Flagsmith CLI issue #129](https://github.com/Flagsmith/flagsmith-cli/issues/129), where the npm wrapper exits 0 on errors. The skill works around it.
## The problem

A coding agent can create a feature flag in one command. Running an experiment **correctly** is much harder, and most mistakes are silent: nothing crashes, the data is just wrong.

- A variant without a key records **zero exposures**, and nothing warns you.
- The code sends `Look_Saved` while the metric is `look_saved`, so no conversions are counted.
- The SDK has events switched off, or is too old to send them.
- The test is far too small to ever detect the change, so it runs for days and proves nothing.
- A variant quietly hurts users for days because nobody checks until the end.
- Someone "calls the winner" at 70% chance to win and ships noise.
- An agent changes what real users see without anyone saying yes.

This skill makes the agent do the **whole job** and catch every one of these.

## What the agent does

| Step | Script | Changes what users see? |
|---|---|---|
| **Plan** how many visitors and days the test needs, then create the flag, keyed variants, metrics and experiment. `--dry-run` first; safe to re-run | `setup.sh` | No: experiment created, not started |
| **Check the code** feeds the experiment: exposure call, events on, exact event names, SDK version | `check-wiring.sh` | No (offline scan) |
| **Start** the test, then check the live split on 40 sample visitors | `start.sh` | **Yes, needs `--confirm <env name>`** |
| **Read results** in plain English and apply the decision rule (guardrails, early harm and broken-split checks included) | `results.sh` | No |
| **Protect users**: if a variant is clearly harming a guardrail early, set enrolment to 0% (everyone gets control) and pause; `--resume` undoes it | `protect.sh` | **Yes, needs `--confirm <env name>`** |
| **Finish**: roll out the chosen version, save a snapshot, verify, print the undo, write `EXPERIMENT_REPORT-<flag>.md` | `finish.sh` | **Yes, needs `--confirm <env name>`** |

### Decisions it can reach

| Decision | When |
|---|---|
| `KEEP RUNNING` | not enough data, or best version under the win threshold |
| `ROLL OUT <variant>` | ≥95% chance to win and no guardrail harmed |
| `TRADE-OFF` | wins the main goal but likely hurts a guardrail, so **a human must choose** |
| `KEEP CONTROL` | the original clearly beats every variant |
| `PROTECT USERS` | before the planned sample size, a guardrail is already ≥99% likely worse, so stop exposing people to it |
| `STOP` | traffic split is broken, so results can't be trusted |

## What makes it different

- **Sample-size planner.** Before anything is built: *"~792 visitors per version ≈ 5.3 days at 300/day."* It warns when a test would take weeks. In the demo run, the agent refused to call a winner at 300 visitors because the plan said 792.
- **Early-harm alarm ("Put out the fire").** A variant that's clearly hurting a guardrail gets flagged long before the test ends, and `protect.sh` stops exposing people to it without losing the data.
- **Wiring checker.** Catches the silent mistakes in the app's code before real traffic is spent.
- **Experiment report.** Every finished test leaves `EXPERIMENT_REPORT-<flag>.md`: hypothesis, plan, rule, final numbers, what the rule recommended vs what the human chose, approval and protection times, and the undo. See [`examples/`](examples).
- **Fills Flagsmith gaps.** Flagsmith's built-in sample-ratio check is skipped during experiments (a TODO in its source), so the skill runs its own. Flagsmith's "pause" keeps serving the variant, so `protect.sh` also sets enrolment to 0%.
- **Verifies its own changes.** After every start, protect and finish, it samples visitors to check the change really reached them. That caught a real difference: Flagsmith before 2.295 completes an experiment but ignores the rollout decision. The skill detects that and says so instead of claiming success.

## Safety around production

- **Three human gates.** `start.sh`, `protect.sh` and `finish.sh` refuse to act unless `--confirm` exactly matches the environment name. Without it they only print `APPROVAL NEEDED` and what would change, so the agent must stop and ask. A wrong name (e.g. "Production" when bound to "Staging") is refused too.
- **The decision rule is fixed at setup** (default: ≥95% chance to win on the primary metric, and no guardrail ≥90% likely worse). The agent can't move the goalposts after seeing data, and a trade-off is always the human's call.
- **Undo is always printed**, and the flag's state before the change is saved.
- **Read-only checks:** split checks use `flagsmith eval` with throwaway identities, so no fake users are stored.
- **Never prints or stores API keys.** Fails loudly on CLI errors, including a bug found while building this: the CLI 2.0.0 npm wrapper exits 0 even when a command fails, so the scripts also check stderr.

## Token efficiency

- The agent never reads raw API JSON. Every CLI call uses `--jq` and prints a few lines.
- IDs live in a small state file (`.flagsmith/experiments/<flag>.env`), so later steps, often days later in a new session, need no lookups.
- SDK snippets and troubleshooting live in `references/`, loaded only when needed.

| What the agent reads | ≈ tokens |
|---|---|
| `SKILL.md` (loaded once) | ≈ 1,970 |
| `setup.sh` (dry run + real run) | ≈ 330 |
| `check-wiring.sh` | ≈ 115 |
| `start.sh` (approval prompt + start) | ≈ 135 |
| `results.sh` (each check) | ≈ 125 |
| `finish.sh` (approval prompt + finish) | ≈ 170 |
| **Skill + every script's output, whole job** | **≈ 2,850** |

Reading results by hand means fetching raw experiment and results JSON (≈570 tokens, measured) and working out rates, the split check and the decision in the agent's own reasoning. `results.sh` returns all of it, already decided, in ≈125 tokens.

## Tests

```bash
python3 tests/validate_skill.py flagsmith-run-experiment   # Agent Skills spec check
bash tests/run.sh                                          # 55 offline tests
```

- **55 tests** run every script against `tests/fake-flagsmith`, a stand-in for the Flagsmith CLI that mimics flags, experiments, approvals, the 5-minute refresh limit and the pre-2.295 rollout behaviour, with no network or Docker needed. They cover the plan maths, dry run, missing warehouse, re-runs, the wiring check on good and broken code, every approval gate, all six decisions, protect and resume, finishing, the report, and the old-version warning.
- **CI runs on Linux and macOS** (the old bash 3.2 that Macs ship with) plus ShellCheck. The macOS run caught a real bug: Apple's `jq` evaluated `any()` differently, which made "not enough data" come out as "keep control". Fixed and covered by a test.

## Install

```bash
# Claude Code: project-level (or ~/.claude/skills/ for all projects)
mkdir -p .claude/skills && cp -r flagsmith-run-experiment .claude/skills/

# GitHub Copilot (Agent mode in VS Code): already set up in this repo via .github/skills/
```

Needs `bash` and the Flagsmith CLI v2+ (`brew install Flagsmith/tap/flagsmith`), authenticated (`flagsmith login`, or an admin API key in `FLAGSMITH_API_KEY`) and a folder bound with `flagsmith init`. Self-hosted Flagsmith needs 2.295+ with Experimentation enabled.

Then ask your agent something like:
> *"A/B test whether showing sample outfits on the first screen gets more new users to save a look."*

## Tested against

- **A real agent:** GitHub Copilot (Agent mode) in VS Code ran the whole job on the FitCheck demo app. It planned the test, set it up, checked the wiring, asked before starting, refused to call a winner before the planned sample size, surfaced a trade-off for the human to decide, asked before finishing, and wrote the report.
- **Real Flagsmith:** self-hosted 2.295.2 (Docker, Flagsmith-database warehouse) with Flagsmith CLI 2.0.0 and `@flagsmith/flagsmith` 12.6.0, on macOS and Linux, with simulated traffic through the real SDK.

## Repo layout

```
flagsmith-run-experiment/   ← the skill (copy this folder into your agent's skills)
├── SKILL.md
├── scripts/      setup.sh · check-wiring.sh · start.sh · results.sh · protect.sh · finish.sh · _lib.sh
└── references/   sdk-wiring.md · troubleshooting.md
demo-app/                   ← FitCheck, the React app used in the demo, with a traffic simulator
examples/                   ← experiment reports from real runs
tests/                      ← fake Flagsmith CLI, 55 offline tests, spec validator
.github/workflows/          ← CI: Linux + macOS + ShellCheck
```

## License

BSD-3-Clause