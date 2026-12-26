#!/usr/bin/env bash
# Guard: ensure tool/vmservice_tests.txt matches actual @Tags(['vmservice']) files.
set -euo pipefail

root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
cd "$root"

# Find tagged files under test/, including files that call vmServiceConnectUri
tagged=$(grep -rlE --include='*_test.dart' "'vmservice'|\"vmservice\"|vmServiceConnectUri" test/ 2>/dev/null | LC_ALL=C sort || true)

# Read listed files, strip empty lines
listed=$(grep -v '^$' tool/vmservice_tests.txt 2>/dev/null | LC_ALL=C sort || true)

# If no tagged files found, fail
if [ -z "$tagged" ]; then
  echo "no vmservice test found: the tag or this guard is wrong"
  exit 1
fi

# Compare
missing=$(comm -23 <(echo "$tagged") <(echo "$listed"))
extra=$(comm -13 <(echo "$tagged") <(echo "$listed"))

if [ -n "$missing" ] || [ -n "$extra" ]; then
  if [ -n "$missing" ]; then
    while IFS= read -r line; do
      echo "missing from tool/vmservice_tests.txt: $line"
    done <<< "$missing"
  fi
  if [ -n "$extra" ]; then
    while IFS= read -r line; do
      echo "listed but not tagged: $line"
    done <<< "$extra"
  fi
  exit 1
fi

# Count files for the success message
count=$(echo "$tagged" | wc -l)
echo "ok: $count vmservice test files listed"
exit 0
