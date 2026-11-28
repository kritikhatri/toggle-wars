---
name: flagsmith-run-experiment
description: Runs a complete A/B test with Flagsmith Experimentation through the Flagsmith CLI. Plans how many visitors the test needs, creates the multivariate flag, keyed variants, metrics and experiment, wires the SDK code, verifies the wiring, starts the test after human approval, watches for early harm, reads results against a decision rule fixed in advance, rolls the winner out to everyone after approval with a recorded undo, and writes an experiment report. Use when the user wants to A/B test, experiment on, or "prove" a change with Flagsmith, check how a running Flagsmith experiment is doing, or roll out an experiment's winner.
license: BSD-3-Clause
compatibility: Needs bash and the Flagsmith CLI v2+ (brew install Flagsmith/tap/flagsmith), logged in (flagsmith login) or FLAGSMITH_API_KEY set, and a directory bound with flagsmith init. Works with Flagsmith Cloud and self-hosted Flagsmith 2.295+ with Experimentation enabled.
metadata:
  author: kritikhatri
  version: "1.1"
---

# Run a Flagsmith experiment, end to end

The job: **question → sample-size plan → test set up → code wired → approved start → results (and early-harm watch) → approved rollout → report → cleanup.**
Each step is a script in `scripts/`. The scripts print a few lines each and keep the IDs in `.flagsmith/experiments/<flag>.env`, so you never need to fetch or read raw API JSON. An experiment runs for days, so expect to resume this job in a later session. The state file is how you pick up where you left off.

## Rules

- **Three changes need the user's explicit "yes" in this conversation**: starting the test, protecting users (pausing it), and finishing it. Those scripts refuse to act without `--confirm "<environment name>"`. Never pass `--confirm` on your own initiative, and never guess the environment name. The script prints it.
- **The decision rule is fixed at setup** (default: roll out at ≥95% chance to win on the primary metric, unless a guardrail metric is ≥90% likely worse). Don't change it after results arrive, and don't declare a winner the script doesn't recommend. A **TRADE-OFF** is always the user's call, never yours.
- Run the scripts from the repo root (where `flagsmith.json` lives). Check the environment with `flagsmith config --jq .environment.name`. If it's a production environment, say so when you ask for approval.
- Never print or commit API keys. Don't edit the flag in Flagsmith while the experiment runs: starting locks its values.
- If a script prints `✗`, stop and fix that before moving on. [references/troubleshooting.md](references/troubleshooting.md) lists the known failures.

## 1. Design (ask before building)

Get these from the user, proposing sensible defaults from the codebase:
- **Question and hypothesis** in one sentence ("Showing sample looks increases the share of new visitors who save a look").
- **Flag name** (snake_case), **control value**, one or more **variant keys** (a key is also the default value).
- **Primary metric**: one event that fires early in a visit (a click, a first action, a signup). Then 0–2 **guardrail metrics** that must not get worse. Add `:down` to a metric when lower is better (errors, cancellations).
- **For the sample-size plan**: today's rate of the primary event (e.g. 20% of visitors), the smallest improvement worth detecting (e.g. +10%), and rough daily visitors. If unknown, ask for a best guess.
- **Environment**: suggest testing in a staging environment first.

## 2. Plan and set up in Flagsmith (nothing is served yet)

```bash
scripts/setup.sh --flag <flag> --variant <key> --metric <primary_event> [--metric <guardrail_event>] \
  --hypothesis "<one sentence>" --baseline <rate> --min-lift <lift> --daily-visitors <n> --dry-run
```
The dry run prints the plan, including **how many visitors and days the test needs**. If that's longer than the user can wait, say so now and suggest a bigger lift or more traffic. Show the plan to the user, then run it again without `--dry-run`. Re-running is safe: existing flags, variants, metrics and experiments are reused, and a previous experiment's state file is archived automatically. If it reports no warehouse: on Flagsmith Cloud, the user enables the managed warehouse in the dashboard. On self-hosted, re-run with `--create-warehouse`.

## 3. Wire the code

Make the smallest change that serves each version and records events. Follow [references/sdk-wiring.md](references/sdk-wiring.md) for the user's SDK. Read only the section you need. The essentials:
1. Initialise the SDK with events enabled.
2. Identify the user with a **stable** ID before reading the flag.
3. Read the flag with `getExperimentFlag` / `useExperiment` (this records the exposure) and render by its value.
4. `trackEvent("<exact metric event>")` where the success happens.

Show the diff and apply it after the user agrees. Then:
```bash
scripts/check-wiring.sh <flag> [src_dir]
```
Every line must be `✓`. It catches the silent killers: wrong event case, events not enabled, exposure not recorded, SDK too old.

## 4. Start (approval gate 1)

Run `scripts/start.sh <flag>` without `--confirm`. It prints exactly what will change. Ask the user, quoting that line. After they say yes:
```bash
scripts/start.sh <flag> --confirm "<environment name>"
```
It starts the test and checks the live split on 40 sample visitors (nothing is stored). Tell the user the dashboard link and when results will be worth reading, using the planned duration from setup.

## 5. Read results

```bash
scripts/results.sh <flag>
```
It prints one line per metric and a `DECISION:` line. Relay them in plain words. Act on the decision:
- **KEEP RUNNING**: say what's missing (data or certainty) and stop. Don't call a winner early.
- **ROLL OUT <variant>** or **KEEP CONTROL**: go to step 6.
- **TRADE-OFF**: present both sides. The user chooses, or keeps the test running.
- **STOP**: the traffic split is broken. Investigate identity handling or caching before trusting anything.
- **PROTECT USERS**: before the planned sample size, a guardrail is already ≥99% likely worse. Tell the user what's being harmed and ask whether to stop exposing people to it. If yes: run `scripts/protect.sh <flag>` without `--confirm`, show the approval line, then `scripts/protect.sh <flag> --confirm "<environment name>"`. It sets enrolment to 0% (everyone gets control) and pauses the test, keeping the data. Undo: `--resume`. Then decide with the user whether to finish with control or fix and resume.

Results refresh at most every 5 minutes. The script says when the next refresh is possible, so don't loop on it.

## 6. Finish (approval gate 2)

Run `scripts/finish.sh <flag> --decision <variant-key|control|disable>` without `--confirm` and show the user what it will do. After they say yes:
```bash
scripts/finish.sh <flag> --decision <choice> --confirm "<environment name>"
```
This completes the experiment through Flagsmith (no redeploy), saves the flag's previous state, checks that sample visitors now get the chosen value, prints the **undo** command, and writes **`EXPERIMENT_REPORT-<flag>.md`**: hypothesis, plan, rule, final numbers, decision, approvals and undo. Give the user the undo command and the report path. If it reports that Flagsmith ignored the rollout decision, the Flagsmith version is too old: tell the user to upgrade.

## 7. Clean up (offer, don't force)

The losing code path is now dead. Offer a follow-up change that removes it and reads the flag's value no longer. Only after that is merged:
`flagsmith feature update <flag> --archive`.

## Resuming later

`.flagsmith/experiments/` holds one state file per flag. Run `ls .flagsmith/experiments/` and go to the step that matches the experiment's status (`created` → 3/4, `running` → 5, `paused` → 5 (protected: decide whether to finish or resume), `completed` → 7).