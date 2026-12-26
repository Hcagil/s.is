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

[ "$fails" -eq 0 ] || { echo "old_app_no_lockout_workflow_test: $fails failed"; exit 1; }
echo "old_app_no_lockout_workflow_test: OK"
