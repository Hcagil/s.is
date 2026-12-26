#!/usr/bin/env bash
# tool/old_app_check.sh with OLD_APP_HEALTH_CMD: an unhealthy stack is ERROR, never a raise.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fails=0
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }

# mkrepo <numbers...> : repo $tmp/r with tags v1.0.N+N, then one untagged commit (HEAD is no tag).
mkrepo() {
  rm -rf "$tmp/r" "$tmp/calls" "$tmp/rc" "$tmp/sum" "$tmp/compose.log"
  mkdir -p "$tmp/r/tool" "$tmp/r/supabase"
  cp "$repo/tool/old_app_check.sh" "$tmp/r/tool/"
  ( cd "$tmp/r"
    git init -q; git config user.email a@mail.test; git config user.name a; git config commit.gpgsign false
    for n in "$@"; do
      echo "$n" > f
      if [ "${WITH_INTEG:-}" = 1 ]; then mkdir -p test/integration; echo "void main(){}" > test/integration/a_test.dart; fi
      if [ "${SEEDS:-}" = 1 ]; then echo "-- SEED-$n" > supabase/seed.sql; fi
      git add -A; git commit -qm "c$n"; git tag "v1.0.$n+$n"
    done
    echo last > g; if [ "${SEEDS:-}" = 1 ]; then echo "-- SEED-NEW" > supabase/seed.sql; fi; git add -A; git commit -qm last )
  printf '#!/usr/bin/env bash\necho "$2" >> "%s/calls"\nrc=$(grep "^$2 " "%s/rc" 2>/dev/null | cut -d" " -f2 || true)\nexit ${rc:-0}\n' "$tmp" "$tmp" > "$tmp/stub.sh"
  chmod +x "$tmp/stub.sh"
  printf '#!/usr/bin/env bash\necho "$*" >> "%s/compose.log"\nexit 0\n' "$tmp" > "$tmp/compose.sh"
  chmod +x "$tmp/compose.sh"
}
# setrc <tag> <rc> : the stub replay exits <rc> for <tag>.
setrc() { echo "$1 $2" >> "$tmp/rc"; }
# run <ENV=val...> : runs the script in the fixture; sets $out $code $calls (sorted, space-joined). Uses the stub replay.
run() {
  code=0; rm -f "$tmp/calls"
  out=$( cd "$tmp/r" && env OLD_APP_REPLAY="$tmp/stub.sh" "$@" bash tool/old_app_check.sh 2>&1 ) || code=$?
  calls=""; [ -f "$tmp/calls" ] && calls=$(sort "$tmp/calls" | paste -sd' ' -)
  return 0
}
# runreal <ENV=val...> : same but with the script's own replay (no stub).
runreal() {
  code=0
  out=$( cd "$tmp/r" && env "$@" bash tool/old_app_check.sh 2>&1 ) || code=$?
  return 0
}
eqv() { [ "$2" = "$3" ] || fail "$1: got '$2', want '$3' (out: $out)"; }
has() { [[ "$out" == *"$2"* ]] || fail "$1: output lacks '$2' (out: $out)"; }

noraise() { [[ "$out" != *"raise_to="* ]] || fail "$1: stdout has raise_to= (out: $out)"; [[ "$go" != *"raise_to="* ]] || fail "$1: GITHUB_OUTPUT has raise_to (go: $go)"; }

cat > "$tmp/compose_ok.sh" <<'EOF'
#!/usr/bin/env bash
case "$*" in *"supabase status"*) echo 'SECRET_KEY="kq7marker"' ;; esac
exit 0
EOF
cat > "$tmp/compose_fail.sh" <<'EOF'
#!/usr/bin/env bash
case "$*" in *"supabase status"*) echo 'SECRET_KEY="kq7marker"' ;; *"flutter test"*) echo "00:05 +3 -1: /work/test/integration/a_test.dart: t [E]"; exit 1 ;; esac
exit 0
EOF
chmod +x "$tmp/compose_ok.sh" "$tmp/compose_fail.sh"
health() { rm -f "$tmp/h.n" "$tmp/h.key" "$tmp/fresh.log" "$tmp/go"; printf '#!/usr/bin/env bash\nn=$(( $(cat "%s/h.n" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/h.n"\necho "$HEALTH_KEY" >> "%s/h.key"\nif %s; then exit 1; fi\nexit 0\n' "$tmp" "$tmp" "$tmp" "$1" > "$tmp/health.sh"; chmod +x "$tmp/health.sh"; printf '#!/usr/bin/env bash\necho x >> "%s/fresh.log"\n' "$tmp" > "$tmp/fresh.sh"; chmod +x "$tmp/fresh.sh"; }
nfresh() { [ -f "$tmp/fresh.log" ] && wc -l < "$tmp/fresh.log" | tr -d ' ' || echo 0; }
relreal() { runreal OLD_APP_MODE=release OLD_APP_MIN=1 OLD_APP_RELEASE_BUILD=200 GITHUB_OUTPUT="$tmp/go" OLD_APP_HEALTH_CMD="$tmp/health.sh" "$@"; go=$(cat "$tmp/go" 2>/dev/null || true); }

# h1
WITH_INTEG=1 mkrepo 101 120
health 'true'
relreal OLD_APP_COMPOSE="$tmp/compose_ok.sh"
eqv h1-code "$code" 1
noraise h1
has h1 "ERROR v1.0.120+120"

# h2
health '[ $n -ge 2 ]'
relreal OLD_APP_COMPOSE="$tmp/compose_fail.sh"
eqv h2-code "$code" 1
noraise h2
has h2 "ERROR v1.0.120+120"
WITH_INTEG=1 mkrepo 101 120

# h3
health 'false'
relreal OLD_APP_COMPOSE="$tmp/compose_fail.sh"
eqv h3-code "$code" 0
has h3 "raise_to=200"
{ [ -s "$tmp/h.key" ] && ! grep -qvxF kq7marker "$tmp/h.key"; } || fail h3-key
! grep -v '^::add-mask::' <<<"$out" | grep -qF kq7marker || fail h3-leak
WITH_INTEG=1 mkrepo 101 120

# h4
health 'true'
relreal OLD_APP_FRESH_CMD="$tmp/fresh.sh" OLD_APP_COMPOSE="$tmp/compose_fail.sh"
eqv h4-code "$code" 1
noraise h4
has h4 "WARNING: old app raise: RELEASE STOPPED, nothing raised"
has h4 "Re-run failed jobs"
eqv h4-fresh "$(nfresh)" 1
! grep -v '^::add-mask::' <<<"$out" | grep -qF kq7marker || fail h4-leak
WITH_INTEG=1 mkrepo 101 120

# h5
health '[ $n -eq 1 ]'
relreal OLD_APP_FRESH_CMD="$tmp/fresh.sh" OLD_APP_COMPOSE="$tmp/compose_ok.sh"
eqv h5-code "$code" 0
noraise h5
eqv h5-fresh "$(nfresh)" 1
WITH_INTEG=1 mkrepo 101 120

[ "$fails" -eq 0 ] || { echo "old_app_health_test: $fails failed"; exit 1; }
echo "old_app_health_test: OK"
