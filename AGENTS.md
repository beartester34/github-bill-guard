# AGENTS.md: GitHub bill check

Instructions for an AI coding agent (Claude Code, Codex, Cursor, Copilot agent, etc.) working for a human who wants to avoid surprise GitHub bills.

## Your job

1. Run `./check.sh` from this repo (or `path/to/github-bill-guard/check.sh` from the human's project). Add `--all-repos` only if the human asks.
2. Read every file in the project's `.github/workflows/`.
3. Report back to the human as a short list:
   - every `WARN` and `UNKNOWN` line from the check, in plain words
   - the `MANUAL` budget step, with the link, as the first item
   - for each workflow: does it run on push to every branch? does it have a `concurrency` group with `cancel-in-progress`? does every job have `timeout-minutes`?
4. Propose exact diffs to the workflow files (see `examples/ci.yml`). Explain each change in one line.
5. Apply a diff only after the human says yes to that diff.

## Rules (do not break these)

- Do not change billing settings, budgets, payment methods or Actions settings. Those are the human's to click.
- Do not run `killswitch.sh --run` or `restore.sh --run`. If the human wants the emergency stop, tell them the command and let them run it in their own terminal.
- Do not create or store tokens. Use the existing `gh` login only.
- Do not push commits just to test CI. Commit locally; push when the human says the work is done.
- Treat `UNKNOWN` as "not checked", never as "safe".
- If a workflow needs to run on every push for a real reason (deploys, required checks), say so and leave it.

## Why

Every push to a private repo can start a paid GitHub Actions run. Agents push often. A $0 budget with "Stop usage when budget limit is reached" is the only hard cap; workflow fixes cut waste under that cap.
