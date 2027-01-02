#!/usr/bin/env bash
# Check local Supabase stack health. Env: HEALTH_KEY, HEALTH_API_URL, HEALTH_PROJECT, HEALTH_TRIES, HEALTH_WAIT.
set -uo pipefail

HEALTH_KEY="${HEALTH_KEY:?HEALTH_KEY is required}"
HEALTH_API_URL="${HEALTH_API_URL:-http://127.0.0.1:54321}"
HEALTH_PROJECT="${HEALTH_PROJECT:-s.is}"
HEALTH_TRIES="${HEALTH_TRIES:-12}"
HEALTH_WAIT="${HEALTH_WAIT:-5}"

check() {
  local project="$HEALTH_PROJECT"
  local api="$HEALTH_API_URL"
  local key="$HEALTH_KEY"
  local s
  for s in db kong auth rest realtime storage; do
    local st
    st=$(docker ps -a --filter "name=^supabase_${s}_${project}$" --format '{{.Status}}')
    if [[ -z "$st" ]]; then
      echo "health: container supabase_${s}_${project} not found" >&2
      return 1
    fi
    if [[ ! "$st" =~ ^Up ]] || [[ "$st" =~ unhealthy ]] || [[ "$st" =~ starting ]]; then
      echo "health: container supabase_${s}_${project} status: $st" >&2
      return 1
    fi
  done

  if ! curl -fsS -m 10 -H "apikey: $key" "$api/auth/v1/health" > /dev/null; then
    echo "health: auth health check failed" >&2
    return 1
  fi

  if ! curl -fsS -m 10 -H "apikey: $key" -H "Authorization: Bearer $key" "$api/rest/v1/" > /dev/null; then
    echo "health: rest health check failed" >&2
    return 1
  fi

  local bucket="health-check-$$-$RANDOM"
  local body="$bucket"
  if ! curl -fsS -m 20 -X POST "$api/storage/v1/bucket" -H "apikey: $key" -H "Authorization: Bearer $key" -H "Content-Type: application/json" -d "{\"id\":\"$bucket\",\"name\":\"$bucket\"}" > /dev/null; then
    echo "health: storage bucket creation failed" >&2
    return 1
  fi
  local rc=0
  if ! curl -fsS -m 20 -X POST "$api/storage/v1/object/$bucket/probe.txt" -H "apikey: $key" -H "Authorization: Bearer $key" -H "Content-Type: text/plain" --data-binary "$body" > /dev/null; then
    echo "health: storage upload failed" >&2
    rc=1
  else
    local downloaded
    downloaded=$(curl -fsS -m 20 -H "apikey: $key" -H "Authorization: Bearer $key" "$api/storage/v1/object/$bucket/probe.txt")
    if [[ "$downloaded" != "$body" ]]; then
      echo "health: storage download mismatch" >&2
      rc=1
    fi
  fi

  curl -fsS -m 20 -X DELETE "$api/storage/v1/object/$bucket/probe.txt" -H "apikey: $key" -H "Authorization: Bearer $key" > /dev/null 2>&1 || true
  curl -fsS -m 20 -X DELETE "$api/storage/v1/bucket/$bucket" -H "apikey: $key" -H "Authorization: Bearer $key" > /dev/null 2>&1 || true

  return $rc
}

i=0
while (( i < HEALTH_TRIES )); do
  if check; then
    echo "health: ok" >&2
    exit 0
  fi
  i=$((i + 1))
  if (( i < HEALTH_TRIES )); then
    sleep "$HEALTH_WAIT"
  fi
done

echo "health: not ok" >&2
docker ps -a --filter "name=_${HEALTH_PROJECT}" >&2
docker logs --tail 30 "supabase_storage_${HEALTH_PROJECT}" >&2
df -h / >&2
exit 1
