#!/usr/bin/env bash
# github-bill-guard: undo a killswitch.sh run.
#
#   ./restore.sh <snapshot.tsv>          dry run: shows what it would turn back on
#   ./restore.sh <snapshot.tsv> --run    asks you to type a confirmation, then acts
#
# Only turns Actions back ON for repos that this snapshot shows were ON before and that
# killswitch.sh turned OFF. Repos that were already off stay off.
set -uo pipefail
HOST=github.com
SNAP="${1:-}"; RUN=0
[ "${2:-}" = "--run" ] && RUN=1
[ -f "$SNAP" ] || { echo "usage: $0 <snapshot.tsv> [--run]"; exit 2; }
api() { gh api --hostname "$HOST" "$@"; }
command -v gh >/dev/null || { echo "gh is not installed"; exit 2; }
api user --jq .login >/dev/null 2>&1 || { echo "gh is not logged in"; exit 2; }

TODO=()
while IFS=$'\t' read -r repo was changed; do
  [ "$repo" = "repo" ] && continue
  [ "$was" = "true" ] && [ "$changed" = "yes" ] || continue
  [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || { echo "  skipping odd line: $repo"; continue; }
  cur=$(api "/repos/$repo/actions/permissions" --jq .enabled 2>/dev/null) || { echo "  could not read $repo"; continue; }
  if [ "$cur" = "false" ]; then TODO+=("$repo"); else echo "  $repo is already on - leaving it"; fi
done < "$SNAP"

[ ${#TODO[@]} -eq 0 ] && { echo "Nothing to restore."; exit 0; }
printf '  would turn ON: %s\n' "${TODO[@]}"
[ $RUN -eq 0 ] && { echo; echo "Dry run only. Nothing changed. Add --run to act."; exit 0; }

[ -t 0 ] || { echo "Refusing: --run needs a human at an interactive terminal."; exit 3; }
PHRASE="turn on actions on ${#TODO[@]} repos"
echo; echo "Before you do this, make sure your budgets are set. To confirm, type exactly:  $PHRASE"
read -r -p "> " typed
[ "$typed" = "$PHRASE" ] || { echo "Did not match. Nothing changed."; exit 3; }

FAILED=0
for r in "${TODO[@]}"; do
  if api -X PUT "/repos/$r/actions/permissions" -F enabled=true >/dev/null 2>&1 \
     && [ "$(api "/repos/$r/actions/permissions" --jq .enabled 2>/dev/null)" = "true" ]; then
    echo "  ON   $r"
  else
    echo "  FAIL $r"; FAILED=$((FAILED+1))
  fi
done
[ $FAILED -gt 0 ] && exit 1
exit 0
