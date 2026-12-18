#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Prevent two PRs from adding the same migration version; release applies duplicates.
shopt -s nullglob
files=(supabase/migrations/*.sql)
shopt -u nullglob

[ ${#files[@]} -eq 0 ] && exit 0

clashes=$(printf '%s\n' "${files[@]}" | xargs -n1 basename | cut -c1-14 | sort | uniq -d)

if [ -n "$clashes" ]; then
  while IFS= read -r v; do
    echo "migration version clash: $v used by:" >&2
    ls supabase/migrations | grep "^${v}.*\\.sql$" | sed 's/^/  /' >&2
  done <<< "$clashes"
  exit 1
fi

# Check against origin/main if available
if ! git rev-parse -q --verify origin/main^{commit} >/dev/null 2>&1; then
  exit 0
fi

newest=$(git ls-tree --name-only origin/main supabase/migrations/ | xargs -n1 basename | cut -c1-14 | grep -E '^[0-9]{14}$' | sort | tail -1 || true)
if [ -z "$newest" ]; then
  exit 0
fi

base=$(git merge-base origin/main HEAD 2>/dev/null || true)
if [ -z "$base" ]; then
  exit 0
fi

# Get added files: committed/staged changes + untracked files
added_files=$(git diff --name-only --diff-filter=A "$base" -- supabase/migrations 2>/dev/null || true)
added_files="$added_files
$(git ls-files --others --exclude-standard -- supabase/migrations 2>/dev/null || true)"

flag=0
while IFS= read -r f; do
  [ -z "$f" ] && continue
  case "$f" in
    *.sql) ;;
    *) continue ;;
  esac
  v=$(basename "$f" | cut -c1-14)
  if [ "$v" \< "$newest" ]; then
    echo "migration version too old: $(basename "$f") is older than $newest on origin/main; rename it with a newer version" >&2
    flag=1
  fi
done <<< "$added_files"

if [ "$flag" -eq 1 ]; then
  exit 1
fi

exit 0
