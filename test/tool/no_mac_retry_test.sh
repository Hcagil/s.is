#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
wf=.github/workflows/no-mac-retry.yml
fx=$PWD/test/fixtures/no_mac_retry
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
S=$tmp/s
fail() { echo "FAIL: $*"; [ ! -s "$tmp/out" ] || tail -20 "$tmp/out"; exit 1; }
step_run() {
  awk -v n="- name: $1" '
    index($0, n) && substr($0, index($0, n) + length(n)) == "" { found = 1; next }
    found && !inrun && /^ *- / { exit }
    found && !inrun && /^ *run: \|/ { inrun = 1; match($0, /^ */); ind = RLENGTH; next }
    inrun { if ($0 ~ /^ *$/) { print ""; next } match($0, /^ */); if (RLENGTH <= ind) exit; if (!body) body = RLENGTH; print substr($0, body + 1) }' "$wf" > "$2"
  [ -s "$2" ] || fail "step '$1' not found"
  ! grep -q '\${{' "$2" || fail "step pastes an expression into its script"
}
step_run "Ask for a new try when only Macs were missing" "$tmp/retry.sh"
# the gates GitHub itself evaluates
grep -qxF "    if: github.event.workflow_run.conclusion == 'failure' && github.event.workflow_run.run_attempt < 4 && github.event.workflow_run.head_repository.full_name == github.repository" "$wf" || fail "job condition changed"
grep -qF 'workflows: [CI, Release]' "$wf" || fail "trigger changed"
mkdir -p "$tmp/bin"

cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "$S/calls"
shift
if [[ "$1" == "-X" ]]; then
  exit 0
fi
path=$1
if [[ -f "$S/fail_once" && "$path" == *"$(cat "$S/fail_once")"* ]]; then
  rm -f "$S/fail_once"
  echo '{"message":"Server Error"}'
  exit 1
fi
case "$path" in
  */jobs?per_page=100) cat "$S/jobs.json" ;;
  *"actions/workflows/ci.yml/runs?"*) cat "$S/ci_runs.json" ;;
  *"actions/workflows/release.yml/runs?"*) 
    if [[ -f "$S/rel_first.json" ]]; then
      cat "$S/rel_first.json"
      rm -f "$S/rel_first.json"
    else
      cat "$S/rel_runs.json"
    fi
    ;;
  *"actions/runs/123"*) 
    n=$(grep -c "rerun-failed-jobs" "$S/calls" || true)
    if [[ "$n" == 0 ]]; then
      cat "$S/run.json"
    else
      jq --argjson n "$n" '.run_attempt+=$n' "$S/after.json"
    fi
    ;;
  *) echo "unexpected" >&2; exit 2 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

cat > "$tmp/bin/sleep" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$tmp/bin/sleep"

setup() {
  rm -rf "$S"
  mkdir -p "$S"
  : > "$S/calls"
  cp "$fx/$1.json" "$S/run.json"
  cp "$fx/$2.json" "$S/jobs.json"
  n=$(jq .run_number "$S/run.json")
  echo '{"workflow_runs":[]}' > "$S/ci_runs.json"
  echo '{"workflow_runs":[]}' > "$S/rel_runs.json"
  jq '.status="completed" | .conclusion="success"' "$S/run.json" > "$S/after.json"
}
go() {
  PATH="$tmp/bin:$PATH" S="$S" GH_TOKEN=x REPO=Hcagil/s.is RUN_ID=123 POLL_SECONDS=0 SETTLE_SECONDS=0 timeout 30 bash -e "$tmp/retry.sh" >"$tmp/out" 2>&1 || true
}
posts() {
  grep -c -- '-X POST repos/Hcagil/s.is/actions/runs/123/rerun-failed-jobs' "$S/calls" || true
}
want() {
  go
  local expected=$1
  local case=$2
  local actual=$(posts)
  if [[ "$actual" -ne "$expected" ]]; then
    fail "case $case: expected $expected posts, got $actual"
  fi
}
edit() {
  jq "$2" "$S/$1" > "$S/x" && mv "$S/x" "$S/$1"
}
newer() {
  local branch=$1
  local event=$2
  local run_number=$3
  local repo=$4
  jq -n --argjson rn "$run_number" --arg br "$branch" --arg ev "$event" --arg rf "$repo" '
    {"workflow_runs":[{"run_number":$rn,"head_branch":$br,"event":$ev,"status":"completed","head_repository":{"full_name":$rf}}]}
  ' > "$S/ci_runs.json"
}

# Cases
setup ci_no_mac_run ci_no_mac_jobs
want 1 "r1 unchanged"

setup release_no_mac_run release_no_mac_jobs
want 1 "r2"

setup release_real_failure_run release_real_failure_jobs
want 0 "r3"

setup pr_superseded_run pr_superseded_jobs
want 0 "r4"

setup ci_no_mac_run ci_no_mac_jobs
edit jobs.json '(.jobs[]|select(.name=="Android checks")|.conclusion)="failure"'
want 0 "r5"

setup ci_no_mac_run ci_no_mac_jobs
edit jobs.json '(.jobs[]|select(.name=="iOS build")|.runner_id)=7'
edit jobs.json '(.jobs[]|select(.name=="iOS build")|.runner_name)="x"'
want 0 "r6"

setup ci_no_mac_run ci_no_mac_jobs
edit jobs.json '(.jobs[]|select(.name=="iOS build")|.steps)=[{"name":"a"}]'
want 0 "r7"

setup ci_no_mac_run ci_no_mac_jobs
edit jobs.json '(.jobs[]|select(.name=="iOS build")|.labels)=["ubuntu-24.04"]'
want 0 "r8"

setup ci_no_mac_run ci_no_mac_jobs
edit jobs.json '(.jobs[]|select(.name=="iOS build")|.conclusion)="success"'
want 0 "r9"

# r10
setup ci_no_mac_run ci_no_mac_jobs
newer main push $(( $(jq .run_number "$S/run.json") + 1 )) Hcagil/s.is
want 0 "r10"
grep -qF 'ci.yml/runs?branch=main&event=push' "$S/calls" || fail "r10: missing ci.yml/runs call"

# r11
edit run.json '.event="pull_request" | .head_branch="feat/x"'
newer feat/x pull_request $(( $(jq .run_number "$S/run.json") + 1 )) Hcagil/s.is
want 0 "r11"
grep -qF 'branch=feat%2Fx&event=pull_request' "$S/calls" || fail "r11: missing pull_request call"

# r12
setup ci_no_mac_run ci_no_mac_jobs
newer main push $(( $(jq .run_number "$S/run.json") - 1 )) Hcagil/s.is
want 1 "r12"

# r13
setup release_no_mac_run release_no_mac_jobs
newer main push $(( $(jq .run_number "$S/run.json") + 50 )) Hcagil/s.is
want 1 "r13"

# r14
setup release_no_mac_run release_no_mac_jobs
echo '{"workflow_runs":[{"id":999,"event":"schedule","status":"in_progress","conclusion":null,"created_at":"2000-01-01T00:00:00Z"}]}' > "$S/rel_first.json"
want 1 "r14"
[ "$(grep -c 'release.yml/runs' "$S/calls")" -ge 2 ] || fail "r14: expected at least 2 release.yml/runs calls"

# r15
for s in "actions/runs/123" "attempts/1/jobs" "ci.yml/runs"; do
  setup ci_no_mac_run ci_no_mac_jobs
  echo "$s" > "$S/fail_once"
  want 1 "r15-$s"
  [[ -f "$S/fail_once" ]] && fail "r15-$s: fail_once still exists"
done

# r16
setup ci_no_mac_run ci_no_mac_jobs
edit jobs.json '(.jobs[]|select(.name=="Android checks")|.conclusion)="failure"'
echo "actions/runs/123" > "$S/fail_once"
want 0 "r16"

# r17: every new try misses the Mac again -> attempts 1,2,3 are retried, then stop
setup ci_no_mac_run ci_no_mac_jobs
edit after.json '.conclusion="failure"'
want 3 "r17 three new tries, no fourth"

# r18: a run already on attempt 3 gets one more, no further
setup ci_no_mac_run ci_no_mac_jobs
edit run.json '.run_attempt=3'
edit after.json '.conclusion="failure" | .run_attempt=3'
want 1 "r18 attempt 3 is the last"

dispatches() { grep -c -- '-X POST repos/Hcagil/s.is/actions/workflows/release.yml/dispatches' "$S/calls" || true; }
started() { go; [ "$(dispatches)" = "$1" ] || fail "case $2: expected $1 dispatches, got $(dispatches)"; }
one() { printf '{"workflow_runs":[{"id":999,"event":"%s","status":"%s","conclusion":"success","created_at":"%s"}]}' "$1" "$2" "$3"; }
rel() { one "$1" completed "$2" > "$S/rel_runs.json"; }
AFTER=2999-01-01T00:00:00Z
BEFORE=2000-01-01T00:00:00Z
new() { setup ci_no_mac_run ci_no_mac_jobs; }

# s1
new
started 1 s1
grep -qF -- '-f ref=main' "$S/calls" || fail "s1 ref"
grep -qF 'inputs[reason]=daily' "$S/calls" || fail "s1 reason"

# s2
new
rel workflow_run "$AFTER"
started 0 s2

# s3
new
rel schedule "$AFTER"
started 0 s3

# s4
new
rel workflow_dispatch "$AFTER"
started 0 s4

# s5
new
rel pull_request "$AFTER"
started 1 s5

# s6
new
rel workflow_run "$BEFORE"
started 1 s6

# s7
new
edit run.json '.run_attempt=3'
edit after.json '.run_attempt=3 | .conclusion="failure"'
started 0 s7

# s8
new
edit run.json '.event="pull_request" | .head_branch="feat/x"'
edit after.json '.event="pull_request" | .head_branch="feat/x"'
started 0 s8

# s9
new
edit run.json '.head_branch="other"'
edit after.json '.head_branch="other"'
started 0 s9

# s10
setup release_no_mac_run release_no_mac_jobs
started 0 s10

# s11
new
one schedule in_progress "$BEFORE" > "$S/rel_first.json"
rel schedule "$BEFORE"
started 1 s11
[ "$(grep -c 'release.yml/runs' "$S/calls")" -ge 2 ] || fail "s11: expected 2 list calls"

setup ci_no_mac_run ci_no_mac_jobs
edit run.json '.conclusion="cancelled"'
want 0 "r19 a cancelled run is never retried"

setup ci_no_mac_run ci_no_mac_jobs
edit run.json '.run_attempt=4'
want 0 "r20 attempt 4 is not retried"

setup ci_no_mac_run ci_no_mac_jobs
edit run.json '.event="pull_request"'
edit after.json '.event="pull_request"'
started 0 s12

setup release_no_mac_run release_no_mac_jobs
edit run.json '.event="push"'
edit after.json '.event="push"'
started 0 s13

setup ci_no_mac_run ci_no_mac_jobs
edit run.json '.conclusion="success"'
started 0 s14

reds=""
check() { go; [ "$(posts)" = "$1" ] || reds="$reds"$'\n'"  $2: expected $1 new tries, got $(posts)"; }
new() { setup ci_no_mac_run ci_no_mac_jobs; }
next() { echo $(( $(jq .run_number "$S/run.json") + 1 )); }

# Append these test cases to the existing test file

# Helper to run a test case without stopping on first failure
# (uses the existing `reds` variable and `check` function)

# Test cases

# a0 (twin) : empty workflow_runs list
new
echo '{"workflow_runs": []}' > "$S/ci_runs.json"
check 1 "a0 empty list of runs: retry"

# a1 : completely empty answer
new
> "$S/ci_runs.json"
check 0 "a1 empty answer: stop"

# a2 : answer without workflow_runs
new
echo '{}' > "$S/ci_runs.json"
check 0 "a2 answer without workflow_runs: stop"

# a3 : error object
new
echo '{"message":"Not Found"}' > "$S/ci_runs.json"
check 0 "a3 error object: stop"

# b0 (twin): newer run of our repository
new
newer main push "$(next)" Hcagil/s.is
check 0 "b0 newer run of our repository: no retry"

# b1 : newer run of another repository
new
newer main push "$(next)" someone/s.is
check 1 "b1 newer run of another repository does not count"

# Final check: report all failures
[ -z "$reds" ] || fail "newer-run check:$reds"

echo "no mac retry: OK"
