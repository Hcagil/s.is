#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"
wf="$repo/.github/workflows/release.yml"

fails=0
fail() { echo "FAIL: $*"; fails=$((fails+1)); }

job_block() { awk -v n="  $1:" '$0==n{f=1;print;next} f&&/^  [a-z_]+:/{exit} f{print}' "$wf"; }
step_block() { job_block "$1" | awk -v t="      - name: $2" '$0==t{f=1;print;next} f&&/^      - name:/{exit} f{print}'; }
lineno() { grep -n -F -x -- "$1" "$wf" | head -1 | cut -d: -f1 || true; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

# n1
job_block old_app | grep -qE '^      actions: read$' || fail

# n2
s=$(step_block old_app "Read the production minimum")
min_line=$(echo "$s" | grep -n -F 'min_supported_build from public.app_config' | head -1 | cut -d: -f1)
rm_line=$(echo "$s" | grep -n -F 'rm -rf supabase/.temp' | head -1 | cut -d: -f1)
if [ -z "$min_line" ] || [ -z "$rm_line" ] || [ "$min_line" -ge "$rm_line" ]; then
  fail
fi

# n3
r=$(step_block old_app "Find the lowest safe build")
echo "$r" | grep -qF 'OLD_APP_HEALTH_CMD="bash tool/stack_health.sh"' || fail
# n4
echo "$r" | grep -qF 'OLD_APP_FRESH_CMD="bash $RUNNER_TEMP/fresh_stack.sh"' || fail
# n5
echo "$r" | grep -qF 'OLD_APP_MAIN_RESULTS="$RUNNER_TEMP/main_results.txt"' || fail

# n6
job_block publish | grep -E '^    if:' | grep -qF "needs.old_app.result != 'cancelled'" || fail
# n7
job_block ios | grep -E '^    if:' | grep -qF "needs.old_app.result != 'cancelled'" || fail

# n8
m=$(step_block old_app "Read the result of the main check of this commit")
echo "$m" | grep -qF 'continue-on-error: true' || fail
awk '/^        run: \|$/{f=1;next} f&&/^          /{sub(/^          /,"");print;next} f{exit}' <<<"$m" > "$tmp/main.sh"
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ -z "${GH_BROKEN:-}" ] || exit 1
case "$*" in
  "run list"*) echo 111 ;;
  "run view 111 --json"*) echo 222 ;;
  "run view --job 222 --log") printf 'Old app builds still work\tcheck\t2026-12-26T10:00:00.1Z %s\n' 'PASS v26.12.414+641 (1426s)' 'EXPECTED BREAK v26.12.1+600 (3s)' 'FAIL v26.12.2+601 (4s)' 'ERROR v26.12.3+602 (5s)' ;;
esac
EOF
chmod +x "$tmp/bin/gh"
PATH="$tmp/bin:$PATH" RUNNER_TEMP="$tmp" SHA=abc bash -eo pipefail "$tmp/main.sh" >/dev/null 2>&1 || fail n8-run
[ "$(cat "$tmp/main_results.txt")" = "PASS v26.12.414+641 (1426s)" ] || fail "n8: got $(cat "$tmp/main_results.txt")"

# n9
echo stale > "$tmp/main_results.txt"
PATH="$tmp/bin:$PATH" RUNNER_TEMP="$tmp" SHA=abc GH_BROKEN=1 bash -eo pipefail "$tmp/main.sh" >/dev/null 2>&1 || true
[ -f "$tmp/main_results.txt" ] && [ ! -s "$tmp/main_results.txt" ] || fail n9

# out of time: the real run block of the replay step
# test/tool/zz_timeout_block.sh
# This test verifies the timeout handling of the "Find the lowest safe build" step.
# It is intended to be spliced into an existing bash test before its end.
# No shebang or exit; $repo is the repository root, fail <msg> exists, set -euo pipefail.

# Extract the step script from the workflow
ot=$(mktemp -d)
awk '/^      - name: Find the lowest safe build$/{s=1;next} s&&/^        run: \|$/{r=1;next} r&&/^      - /{exit} r&&/^      #/{exit} r{sub(/^          /,"");print}' "$repo/.github/workflows/release.yml" > "$ot/step.sh"

# Prepare stubs
mkdir -p "$ot/bin" "$ot/w/tool"
cat >"$ot/bin/gh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$ot/bin/gh"

cat >"$ot/bin/timeout" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$TIMEOUT_LOG"
shift 3
exec "$REAL_TIMEOUT" -k 1s 2s "$@"
EOF
chmod +x "$ot/bin/timeout"

cat >"$ot/w/tool/old_app_check.sh" <<'EOF'
#!/usr/bin/env bash
case "$FAKE" in
  hang) sleep 30 ;;
  killed) exit 137 ;;
  broken) exit 1 ;;
  ok) echo raise_to=200 >> "$GITHUB_OUTPUT"; exit 0 ;;
esac
EOF
chmod +x "$ot/w/tool/old_app_check.sh"

real=$(command -v timeout)

run_step() {
  : > "$ot/go"
  rm -f "$ot/tl"
  rc=0
  o=$(
    cd "$ot/w" &&
    FAKE=$1 \
    TIMEOUT_LOG="$ot/tl" \
    REAL_TIMEOUT="$real" \
    PATH="$ot/bin:$PATH" \
    GITHUB_OUTPUT="$ot/go" \
    RUNNER_TEMP="$ot" \
    OLD_APP_RELEASE_BUILD=200 \
    OLD_APP_MIN=1 \
    bash -eo pipefail "$ot/step.sh" 2>&1
  ) || rc=$?
}

line='::error::RELEASE STOPPED, nothing raised: the old app check ran out of time (330 minutes).'

# Test cases
run_step hang
if [[ $rc -ne 124 ]]; then
  fail "t-hang: rc=$rc, o=$o"
fi
if ! grep -qxF "$line" <<<"$o"; then
  fail "t-hang: missing expected line"
fi
if grep -qF raise_to "$ot/go"; then
  fail "t-hang: raise_to should not be set"
fi
if ! grep -qF -- "-k 1m 330m" "$ot/tl"; then
  fail "t-hang: timeout log missing expected flags"
fi

run_step killed
if [[ $rc -ne 137 ]]; then
  fail "t-killed: rc=$rc, o=$o"
fi
killed_line='::error::RELEASE STOPPED, nothing raised: the old app check was killed (exit 137: out of memory, or still running after the 330 minute limit).'
if ! grep -qxF "$killed_line" <<<"$o"; then
  fail "t-killed: missing expected line"
fi
if grep -qF raise_to "$ot/go"; then
  fail "t-killed: raise_to should not be set"
fi

run_step broken
if [[ $rc -ne 1 ]]; then
  fail "t-broken: rc=$rc, o=$o"
fi
if grep -qF "out of time" <<<"$o"; then
  fail "t-broken: should not contain out of time message"
fi

run_step ok
if [[ $rc -ne 0 ]]; then
  fail "t-ok: rc=$rc, o=$o"
fi
if grep -qF "$line" <<<"$o"; then
  fail "t-ok: should not contain error line"
fi
if ! grep -qF raise_to=200 "$ot/go"; then
  fail "t-ok: raise_to not set in output"
fi

rm -rf "$ot"

[ "$fails" -eq 0 ] || { echo "old_app_no_lockout_workflow_test: $fails failed"; exit 1; }
echo "old_app_no_lockout_workflow_test: OK"
