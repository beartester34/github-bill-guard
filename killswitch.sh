#!/usr/bin/env bash
# github-bill-guard: emergency stop for GitHub Actions on repos you own.
#
#   ./killswitch.sh                    dry run: shows what it would do, changes nothing
#   ./killswitch.sh --run              asks you to type a confirmation, then acts
#   ./killswitch.sh --run --include-public   also public repos (off by default: it breaks other people's CI)
#
# What it does, in order:
#   1. lists repos you own (private, not archived, not forks unless --include-forks)
#   2. saves which ones have Actions ON right now (a snapshot you can restore from)
#   3. turns Actions OFF only on those that were ON
#   4. cancels queued / running workflow runs in those repos
#   5. reads everything back and reports what worked and what failed
# Undo with: ./restore.sh <snapshot file>
#
# It stops Actions only. It does not delete artifacts/packages (storage keeps billing)
# and does not touch Codespaces, Copilot or anything else. Budgets are still your real cap.
#
# Safety: there is no --yes flag on purpose. A human must type the phrase in a terminal.
set -uo pipefail
HOST=github.com
RUN=0; PUBLIC=0; FORKS=0
for a in "$@"; do
  case "$a" in
    --run) RUN=1 ;;
    --include-public) PUBLIC=1 ;;
    --include-forks) FORKS=1 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done
api() { gh api --hostname "$HOST" "$@"; }
command -v gh >/dev/null || { echo "gh is not installed"; exit 2; }
LOGIN=$(api user --jq .login 2>/dev/null) || { echo "gh is not logged in. Run: gh auth login"; exit 2; }

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/github-bill-guard"
mkdir -p "$STATE_DIR"; chmod 700 "$STATE_DIR"

echo "Account: $LOGIN ($HOST)"
FILTER='.[] | select(.archived|not) | select(.owner.login=="'"$LOGIN"'")'
[ $PUBLIC -eq 0 ] && FILTER="$FILTER | select(.private)"
[ $FORKS -eq 0 ] && FILTER="$FILTER | select(.fork|not)"
REPOS=$(api --paginate "/user/repos?affiliation=owner&per_page=100" --jq "$FILTER | .full_name") || { echo "could not list repos; nothing changed"; exit 2; }
[ -z "$REPOS" ] && { echo "no matching repos; nothing to do"; exit 0; }

# Read current state of each repo (read-only).
ON=(); OFF=0; ERR=0
while read -r r; do
  [ -z "$r" ] && continue
  sleep 0.3   # be polite to the API
  e=$(api "/repos/$r/actions/permissions" --jq .enabled 2>/dev/null) || { echo "  could not read $r"; ERR=$((ERR+1)); continue; }
  if [ "$e" = "true" ]; then ON+=("$r"); else OFF=$((OFF+1)); fi
done <<< "$REPOS"

echo "Repos in scope: $(printf '%s\n' "$REPOS" | grep -c .)  |  Actions ON: ${#ON[@]}  |  already OFF: $OFF  |  unreadable: $ERR"
[ ${#ON[@]} -eq 0 ] && { echo "Nothing to turn off."; exit 0; }
printf '  would turn OFF: %s\n' "${ON[@]}"

if [ $RUN -eq 0 ]; then
  echo; echo "Dry run only. Nothing changed. Re-run with --run to act."; exit 0
fi

[ -t 0 ] || { echo "Refusing: --run needs a human at an interactive terminal."; exit 3; }
PHRASE="turn off actions on ${#ON[@]} repos"
echo; echo "To confirm, type exactly:  $PHRASE"
read -r -p "> " typed
[ "$typed" = "$PHRASE" ] || { echo "Did not match. Nothing changed."; exit 3; }

SNAP="$STATE_DIR/killswitch-$(date -u +%Y%m%dT%H%M%SZ).tsv"
printf 'repo\twas_enabled\tchanged\n' > "$SNAP"; chmod 600 "$SNAP"
FAILED=0
for r in "${ON[@]}"; do
  if api -X PUT "/repos/$r/actions/permissions" -F enabled=false >/dev/null 2>&1 \
     && [ "$(api "/repos/$r/actions/permissions" --jq .enabled 2>/dev/null)" = "false" ]; then
    printf '%s\ttrue\tyes\n' "$r" >> "$SNAP"; echo "  OFF  $r"
  else
    printf '%s\ttrue\tFAILED\n' "$r" >> "$SNAP"; echo "  FAIL $r (could not turn off - check repo settings or org policy)"; FAILED=$((FAILED+1))
  fi
done

echo "Cancelling queued and running workflow runs..."
for r in "${ON[@]}"; do
  for st in queued in_progress waiting requested pending; do
    ids=$(api "/repos/$r/actions/runs?status=$st&per_page=100" --jq '.workflow_runs[].id' 2>/dev/null) || continue
    for id in $ids; do
      api -X POST "/repos/$r/actions/runs/$id/cancel" >/dev/null 2>&1 && echo "  cancel requested: $r run $id" || echo "  cancel failed: $r run $id (try: gh api -X POST /repos/$r/actions/runs/$id/force-cancel)"
    done
  done
done
echo "Note: GitHub accepts cancels asynchronously; check the Actions tab in a minute. Minutes already used are still billed."

echo; echo "Snapshot saved: $SNAP"
echo "Undo later with: $(dirname "$0")/restore.sh \"$SNAP\""
[ $FAILED -gt 0 ] && { echo "$FAILED repo(s) could not be turned off - see FAIL lines above."; exit 1; }
exit 0
