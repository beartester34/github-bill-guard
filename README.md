# github-bill-guard

Stop GitHub from billing you a surprise amount when AI coding agents push all day.

In December 2026 a developer found $35k+ of GitHub charges. Claude Code and Codex were pushing to his private repos, and every push started a GitHub Actions run. Each run was cheap. Thousands of them were not.

This repo is three things:

1. **5 minutes of clicks** that put a hard $0 cap on GitHub's paid usage (no code).
2. **`check.sh`**, a read-only check of your account and workflow files.
3. **`killswitch.sh`**, an emergency stop for Actions on all your repos, with an undo.

There is also an [`AGENTS.md`](AGENTS.md) you can hand to your coding agent so it runs the check and fixes your workflow files with your OK.

---

## Step 1: put a hard cap on spend (do this first)

A $0 budget with the stop box ticked means: your free allowance still works, and once it runs out, things stop instead of billing your card.

1. Go to **Settings → Billing and licensing → Budgets and alerts**: https://github.com/settings/billing/budgets
2. Click **New budget → Product-level budget**, pick a product, scope **Account**, amount **$0**.
3. Tick **Stop usage when budget limit is reached**. Without this box the budget only sends emails and keeps billing.
4. Tick **Receive budget threshold alerts** and click **Create budget**.
5. Repeat for **every product in the dropdown**: Actions, Codespaces, Packages, Git LFS, Sandbox, Spark and any others listed. Then add one **AI credits budget** at $0 with the stop box ticked.
6. On the same page, turn **Included usage alerts** on (emails at 90% and 100% of your free allowance for Actions, Packages, LFS and Codespaces).
7. If you own any organizations, do all of the above again in each one. Your personal budgets do not cover them.

**Done when:** every product on your budgets page shows a $0 budget with status "Usage blocked" (or $0 spent), and every org you own has the same.

Things to know:

- A budget only counts usage from the day you create it. It will not undo a bill you already ran up. Set it before you need it.
- GitHub's budgets page says it: if no budget is set, usage for that product is unlimited (when you have a payment method on file).
- The repo owner pays for Actions, not the person or bot that pushed. Anyone with write access can start runs.
- Copilot seats are a licence; a budget can't stop a seat. Metered Copilot usage (AI credits) can be stopped by the AI credits budget.
- Removing your payment method also blocks paid usage after the free allowance, but you can't remove it while you owe money.

Docs: [Budgets and alerts](https://docs.github.com/en/billing/concepts/budgets-and-alerts) · [Set up budgets](https://docs.github.com/en/billing/how-tos/set-up-budgets) · [Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)

## Step 2: check what you have

Needs the [GitHub CLI](https://cli.github.com) logged in (`gh auth login`), `python3` and PyYAML.

```bash
git clone https://github.com/beartester34/github-bill-guard
cd your-project
../github-bill-guard/check.sh                # account + this repo's workflows
../github-bill-guard/check.sh --all-repos    # every repo you own (slow, paced)
```

It checks this month's GitHub spend, which orgs need their own budgets, and your workflow files. It prints `OK`, `WARN`, `INFO`, `MANUAL` or `UNKNOWN`. `UNKNOWN` means it could not check, never that you are safe.

It cannot read your personal budgets: GitHub has no API for that, so it tells you to look. It changes nothing.

## Step 3: stop paying for runs nobody needs

Agents push to *find out* if their change works, so CI runs on every small edit. Fix the workflow file:

```yaml
on:
  pull_request:            # run on PRs...
  push:
    branches: [main]       # ...and on main, not on every agent branch push

concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}   # a new push cancels the old PR run; main runs finish

jobs:
  test:
    runs-on: ubuntu-latest
    timeout-minutes: 15    # GitHub's default is 360
    steps:
      - uses: actions/checkout@v4
      - run: make test
```

Full example: [`examples/ci.yml`](examples/ci.yml). Also worth doing:

- Tell your agent to commit locally and push only when a piece of work is done.
- Standard runners on **public** repos are free. Larger runners (more cores, GPU) bill even on public repos. macOS and Windows minutes cost more than Linux.
- Cancelled runs still bill for the minutes they already used.

## Step 4: the emergency stop

```bash
./killswitch.sh          # dry run: shows which repos have Actions on
./killswitch.sh --run    # you type a phrase to confirm, then it acts
```

It turns Actions off on your private repos that have it on, cancels queued and running jobs, and saves a snapshot. Public repos and forks are left alone unless you add `--include-public` / `--include-forks`.

Undo:

```bash
./restore.sh ~/.local/state/github-bill-guard/killswitch-<time>.tsv          # dry run
./restore.sh ~/.local/state/github-bill-guard/killswitch-<time>.tsv --run    # turns back on only what it turned off
```

There is no `--yes` flag on purpose. A person has to type the phrase in a terminal, so an agent can't fire it in a loop.

It stops Actions only. Stored artifacts and packages keep billing for storage, and other products are untouched. Your budgets are the real cap; this is the panic button.

## What this can't protect you from

- Spend before you created your budgets.
- Organizations or enterprises you don't set budgets in.
- Copilot seats and other licences.
- Your AI agents' own bills (Anthropic, OpenAI, etc.). Cap those in each vendor's console.

## Safety

- Read-only by default. `killswitch.sh` and `restore.sh` only act with `--run` plus a typed phrase.
- Uses your existing `gh` login. Stores no tokens. Talks only to `api.github.com`. No telemetry.
- `check.sh` needs read access. The kill switch needs admin on the repos (to change Actions settings) and Actions write (to cancel runs).

## License

MIT
