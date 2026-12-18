#!/usr/bin/env bash
# github-bill-guard: read-only check of your GitHub billing exposure.
# Changes nothing. Uses your existing `gh` login. Stores no tokens.
#
#   ./check.sh                 account + this folder's .github/workflows
#   ./check.sh --all-repos     also scan workflows in every repo you own (slow, paced)
#   ./check.sh --path DIR      scan workflows in DIR instead of the current folder
#   --include-forks            with --all-repos, also scan your forks (skipped by default)
#
# Exit code: 0 = all OK, 1 = something to fix (WARN), 2 = could not check something (UNKNOWN).
set -uo pipefail

HOST=github.com
ALL=0; FORKS=0; DIR=.
while [ $# -gt 0 ]; do
  case "$1" in
    --all-repos) ALL=1 ;;
    --include-forks) FORKS=1 ;;
    --path) DIR="${2:?--path needs a folder}"; shift ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORST=0
say() { # level, message
  case "$1" in
    WARN) [ $WORST -lt 1 ] && WORST=1 ;;
    UNKNOWN) WORST=2 ;;
  esac
  printf '%-8s %s\n' "$1" "$2"
}
api() { gh api --hostname "$HOST" "$@"; }

command -v gh >/dev/null || { echo "gh (GitHub CLI) is not installed: https://cli.github.com"; exit 2; }
LOGIN=$(api user --jq .login 2>/dev/null) || { echo "gh is not logged in to $HOST. Run: gh auth login"; exit 2; }
echo "== github-bill-guard check for account: $LOGIN ($HOST) =="
echo

echo "-- 1. Budgets (the thing that actually stops charges)"
say MANUAL "GitHub has no API to read personal-account budgets. Open https://github.com/settings/billing/budgets and confirm a \$0 budget with 'Stop usage when budget limit is reached' for every product listed."

echo
echo "-- 2. This month's spend"
Y=$(date -u +%Y); M=$(date -u +%-m)
if U=$(api "/users/$LOGIN/settings/billing/usage/summary?year=$Y&month=$M" 2>&1); then
  ROWS=$(printf '%s' "$U" | python3 -c '
import json,sys
d=json.load(sys.stdin)
items=d.get("usageItems") or d.get("usage_items") or []
for i in items:
    p=i.get("product") or i.get("sku") or "?"
    g=float(i.get("grossAmount",0) or 0); n=float(i.get("netAmount",0) or 0)
    print(f"{p}\t{g:.2f}\t{n:.2f}")
' 2>/dev/null)
  if [ -z "$ROWS" ]; then
    say OK "no metered usage reported for $Y-$M"
  else
    while IFS=$'\t' read -r p g n; do
      if awk "BEGIN{exit !($n > 0)}"; then say WARN "$p: billed \$$n this month (gross \$$g)"; else say OK "$p: \$$n billed (gross \$$g, covered by free allowance)"; fi
    done <<< "$ROWS"
  fi
else
  if grep -q '"user" scope' <<< "$U"; then
    say UNKNOWN "your gh login can't read billing. Run: gh auth refresh -h $HOST -s user   (or look at https://github.com/settings/billing/usage)"
  else
    say UNKNOWN "could not read usage ($(head -c 100 <<< "$U")). Look at https://github.com/settings/billing/usage"
  fi
fi

echo
echo "-- 3. Organizations you administer (each needs its OWN budgets)"
ORGS=$(api --paginate "/user/memberships/orgs?state=active&per_page=100" --jq '.[] | select(.role=="admin") | .organization.login' 2>/dev/null) || ORGS="__ERR__"
if [ "$ORGS" = "__ERR__" ]; then
  say UNKNOWN "could not list your organizations"
elif [ -z "$ORGS" ]; then
  say OK "you administer no organizations"
else
  while read -r o; do
    [ -z "$o" ] && continue
    if B=$(api "/organizations/$o/settings/billing/budgets" 2>/dev/null); then
      HARD=$(printf '%s' "$B" | python3 -c 'import json,sys;b=json.load(sys.stdin).get("budgets",[]);print(sum(1 for x in b if x.get("prevent_further_usage")), len(b))' 2>/dev/null)
      set -- $HARD
      if [ "${1:-0}" -gt 0 ]; then say OK "org $o: ${1} of ${2} budgets stop usage (check they cover every product)"; else say WARN "org $o: no budget stops usage - set them at https://github.com/organizations/$o/settings/billing/budgets"; fi
    else
      say UNKNOWN "org $o: could not read budgets (needs org Administration: read). Check https://github.com/organizations/$o/settings/billing/budgets"
    fi
  done <<< "$ORGS"
fi

echo
echo "-- 4. Workflow files"
lint() { python3 "$HERE/lib/wfcheck.py" "$@" | while IFS=$'\t' read -r lvl label file msg; do say "$lvl" "$label/$file: $msg"; done; }
shopt -s nullglob
LOCAL=("$DIR"/.github/workflows/*.yml "$DIR"/.github/workflows/*.yaml)
if [ ${#LOCAL[@]} -gt 0 ]; then lint "local" "${LOCAL[@]}"; else say INFO "no workflows in $DIR/.github/workflows"; fi
# lint prints in a subshell, so bump() re-reads the levels to set the exit code
bump() { local o; o=$(python3 "$HERE/lib/wfcheck.py" "$@" 2>/dev/null); grep -q '^UNKNOWN' <<< "$o" && WORST=2; grep -q '^WARN' <<< "$o" && [ $WORST -lt 1 ] && WORST=1; return 0; }
[ ${#LOCAL[@]} -gt 0 ] && bump local "${LOCAL[@]}"

if [ $ALL -eq 1 ]; then
  TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
  REPOS=$(api --paginate "/user/repos?affiliation=owner&per_page=100" --jq ".[] | select(.archived|not) | select($FORKS == 1 or (.fork|not)) | .full_name" 2>/dev/null) || { say UNKNOWN "could not list your repos"; REPOS=""; }
  n=0
  while read -r r; do
    [ -z "$r" ] && continue
    n=$((n+1)); sleep 1   # be polite to the API
    FILES=$(api "/repos/$r/contents/.github/workflows" --jq '.[] | select(.type=="file") | .name' 2>/dev/null) || continue
    d="$TMP/$n"; mkdir -p "$d"; got=()
    while read -r f; do
      case "$f" in *.yml|*.yaml) ;; *) continue ;; esac
      [[ "$f" =~ ^[A-Za-z0-9._-]+$ ]] || { say UNKNOWN "$r: skipped odd file name"; continue; }
      api -H "Accept: application/vnd.github.raw" "/repos/$r/contents/.github/workflows/$f" > "$d/$f" 2>/dev/null && got+=("$d/$f")
    done <<< "$FILES"
    if [ ${#got[@]} -gt 0 ]; then
      lint "$r" "${got[@]}"
      bump "$r" "${got[@]}"
    fi
  done <<< "$REPOS"
  say INFO "scanned $n repos you own"
fi

echo
echo "-- What this check cannot see: personal budgets, enterprise budgets, Copilot billed to an org, spend from other vendors (your AI agent subscriptions)."
exit $WORST
