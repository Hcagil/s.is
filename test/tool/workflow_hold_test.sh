#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
wf=.github/workflows/release.yml
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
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
mkdir -p "$tmp/bin" "$tmp/work/tool"
step_run "Wait for the end of the hour when the change is quiet" "$tmp/hold.sh"
grep -qF 'EVENT: ${{ github.event_name }}' "$wf" || fail "EVENT not passed"
grep -qF 'REASON: ${{ inputs.reason }}' "$wf" || fail "REASON not passed"

# Stand‑in for gh
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
LOG=${LOG:-/dev/null}
echo "$*" >>"$LOG"
case "$*" in
  run\ list\ --workflow\ ci.yml*) echo abc123 ;;
  release\ list*) echo v1 ;;
  run\ list\ --workflow\ release.yml*) 
    STATE=${STATE:-/dev/null}
    COUNTER=$(cat "$STATE" 2>/dev/null || echo 0)
    COUNTER=$((COUNTER+1))
    echo "$COUNTER" >"$STATE"
    POLLS=${POLLS_BEFORE_URGENT:-0}
    if [ "$COUNTER" -gt "$POLLS" ]; then echo 1; else echo 0; fi
    ;;
  *) echo unexpected to stderr; exit 2 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

# Stand‑in for release_kind.sh
cat >"$tmp/work/tool/release_kind.sh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "quiet=$KIND"
STUB
chmod +x "$tmp/work/tool/release_kind.sh"

# Stand‑in for sleep
cat >"$tmp/bin/sleep" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "sleep $*" >>"$LOG"
exit 0
STUB
chmod +x "$tmp/bin/sleep"

run() {
  : > "$tmp/log"
  rm -f "$tmp/state"
  rc=0
  (cd "$tmp/work" && LOG="$tmp/log" STATE="$tmp/state" EVENT="$2" REASON="$3" KIND="$4" POLLS_BEFORE_URGENT=2 GH_TOKEN=x GH_REPO=o/r PATH="$tmp/bin:$PATH" timeout 60 $1 "$tmp/hold.sh") >"$tmp/out" 2>&1 || rc=$?
  echo "$rc" >"$tmp/rc"
}

waited() {
  grep -q '^run list --workflow release.yml' "$tmp/log"
}

# Test cases
for sh in "bash -e" "bash -eo pipefail"; do
  # 1. workflow_run "" quiet=true
  run "$sh" workflow_run "" true
  [ "$(cat $tmp/rc)" -eq 0 ] || fail "workflow_run '' quiet=true rc"
  waited || fail "workflow_run '' quiet=true not waited"
  grep -q '^sleep ' "$tmp/log" || fail "workflow_run '' quiet=true no sleep"

  # 2. workflow_dispatch daily true
  run "$sh" workflow_dispatch daily true
  [ "$(cat $tmp/rc)" -eq 0 ] || fail "workflow_dispatch daily true rc"
  waited || fail "workflow_dispatch daily true not waited"
  grep -q '^sleep ' "$tmp/log" || fail "workflow_dispatch daily true no sleep"

  # 3. workflow_run "" false
  run "$sh" workflow_run "" false
  [ "$(cat $tmp/rc)" -eq 0 ] || fail "workflow_run '' false rc"
  ! waited || fail "workflow_run '' false waited"

  # 4. workflow_dispatch daily false
  run "$sh" workflow_dispatch daily false
  [ "$(cat $tmp/rc)" -eq 0 ] || fail "workflow_dispatch daily false rc"
  ! waited || fail "workflow_dispatch daily false waited"

  # 5. workflow_dispatch urgent true
  run "$sh" workflow_dispatch urgent true
  [ "$(cat $tmp/rc)" -eq 0 ] || fail "workflow_dispatch urgent true rc"
  ! waited || fail "workflow_dispatch urgent true waited"
  ! grep -q '^sleep ' "$tmp/log" || fail "workflow_dispatch urgent true sleep"

  # 6. workflow_dispatch 'crash for everyone' true
  run "$sh" workflow_dispatch 'crash for everyone' true
  [ "$(cat $tmp/rc)" -eq 0 ] || fail "workflow_dispatch crash for everyone rc"
  ! waited || fail "workflow_dispatch crash for everyone waited"

  # 7. workflow_dispatch 'daily fix for a crash' true
  run "$sh" workflow_dispatch 'daily fix for a crash' true
  [ "$(cat $tmp/rc)" -eq 0 ] || fail "workflow_dispatch daily fix for a crash rc"
  ! waited || fail "workflow_dispatch daily fix for a crash waited"

  # 8. schedule "" true
  run "$sh" schedule "" true
  [ "$(cat $tmp/rc)" -eq 0 ] || fail "schedule '' true rc"
  ! waited || fail "schedule '' true waited"
done

echo "workflow hold: OK"
