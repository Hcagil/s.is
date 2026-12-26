#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

wf=.github/workflows/ci.yml
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*"; exit 1; }

# Grab the android-tests job block
job=$(awk '
  $0=="  android-tests:"{f=1;print;next}
  f && /^  [A-Za-z0-9_-]+:$/{exit}
  f
' "$wf")
[ -n "$job" ] || fail "no android-tests job"

# 1. Extract shard list
shard_line=$(awk '/shard: \[/ {print; exit}' <<<"$job")
shard_nums=$(sed -n 's/.*shard: \[\([^]]*\)\].*/\1/p' <<<"$shard_line")
# Remove commas and spaces, split into array
IFS=',' read -ra nums <<<"$shard_nums"
# Trim spaces
for i in "${!nums[@]}"; do nums[$i]=$(echo "${nums[$i]}" | xargs); done
N=${#nums[@]}
[ "$N" -ge 2 ] || fail "shard list has less than 2 entries"

# Verify sequential 0..N-1
for i in $(seq 0 $((N-1))); do
  [ "${nums[$i]}" = "$i" ] || fail "shard list not sequential 0..$((N-1))"
done

# 2. Extract run line
run_line=$(awk '
  $0=="      - name: Test"{f=1;next}
  f && $0 ~ /^      - name:/ {exit}
  f
' <<<"$job")
run_line=${run_line#"      - name: Test"}
run_line=${run_line#"      run: "}
[ -n "$run_line" ] || fail "no run line after Test"
[[ "$run_line" == *"-e TZ=JST-9 flutter flutter test "* ]] || fail "run line missing required prefix"

# 3. Check NR % N == pattern
nr_pattern=$(grep -oE 'NR % [0-9]+' <<<"$run_line")
[ -n "$nr_pattern" ] || fail "no NR % N pattern in run line"
[[ "$nr_pattern" == "NR % $N" ]] || fail "NR % pattern does not match shard count"

# 4. Execute each shard
for s in $(seq 0 $((N-1))); do
  cmd=${run_line}
  # Replace everything up to and including "flutter flutter test " with printf
  cmd=${cmd#*flutter flutter test }
  cmd="printf '%s\n' $cmd"
  # Replace ${{ matrix.shard }} with current shard number
  cmd=${cmd//'${{ matrix.shard }}'/$s}
  [[ "$cmd" == *'${{'* ]] && fail "shard $s still contains \${{ matrix.shard }}"
  # Run the command
  bash -eo pipefail -c "$cmd" >"$tmp/shard$s"
  # Ensure output is not empty or just a newline
  if [ ! -s "$tmp/shard$s" ] || [ "$(tr -d '\n' <"$tmp/shard$s")" = "" ]; then
    fail "shard $s produced empty output"
  fi
done

# 5. Compare results
cat "$tmp"/shard* | LC_ALL=C sort >"$tmp/got"
find test -name '*_test.dart' | LC_ALL=C sort >"$tmp/want"

# Check for duplicates
dup=$(LC_ALL=C sort "$tmp/got" | uniq -d)
[ -z "$dup" ] || fail "duplicate test files found:\n$dup"

# Check for missing or extra files
diff_out=$(diff -u "$tmp/want" "$tmp/got" || true)
if [ -n "$diff_out" ]; then
  echo "Difference between expected and actual test files:"
  echo "$diff_out" | head -n 20
  fail "test file mismatch"
fi

# Success message
file_count=$(wc -l <"$tmp/want")
echo "ci test split: OK $N shards, $file_count files"
