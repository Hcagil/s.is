#!/usr/bin/env bash
# tool/stack_health.sh against a real local stack: stops and restarts its storage and auth containers.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"

# require env
for v in HEALTH_PROJECT HEALTH_API_URL HEALTH_KEY; do
  if [ -z "${!v:-}" ]; then
    echo "stack_health_test: set $v"
    exit 1
  fi
done

# safety
if [ "$HEALTH_PROJECT" = "s.is" ] && [ "${CI:-}" != true ]; then
  echo "stack_health_test: refusing to stop containers of the shared stack s.is"
  exit 1
fi

export HEALTH_PROJECT HEALTH_API_URL HEALTH_KEY

storage="supabase_storage_$HEALTH_PROJECT"
auth="supabase_auth_$HEALTH_PROJECT"

trap 'docker start "$storage" "$auth" >/dev/null 2>&1 || true' EXIT

fails=0
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }
all=""

check() {
  code=0
  out=$(HEALTH_TRIES=3 HEALTH_WAIT=2 bash "$repo/tool/stack_health.sh" 2>&1) || code=$?
  all+="$out"$'\n'
}

healthy() {
  for _ in $(seq 1 20); do
    check
    [ "$code" = 0 ] && return 0
    sleep 3
  done
  return 1
}

# (1) healthy stack
healthy || fail "healthy stack: $out"

# (2) stop storage
docker stop "$storage" >/dev/null
check
[ "$code" != 0 ] || fail "storage stopped but exit 0"

# (3) start storage
docker start "$storage" >/dev/null
healthy || fail "not healthy after storage start: $out"

# (4) stop auth
docker stop "$auth" >/dev/null
check
[ "$code" != 0 ] || fail "auth stopped but exit 0"

# (5) start auth
docker start "$auth" >/dev/null
healthy || fail "not healthy after auth start: $out"

# (6) key not printed
if grep -qF -- "$HEALTH_KEY" <<<"$all"; then
  fail "the key was printed"
fi

# end
if [ "$fails" -eq 0 ]; then
  echo "stack_health_test: OK"
else
  echo "stack_health_test: $fails failed"
  exit 1
fi
