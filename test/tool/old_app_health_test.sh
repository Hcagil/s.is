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
case "$*" in *"supabase status"*) echo 'SECRET_KEY="kq7marker"' ;; *"flutter test"*) echo '00:00 +1: All tests passed!' ;; esac
exit 0
EOF
cat > "$tmp/compose_fail.sh" <<'EOF'
#!/usr/bin/env bash
case "$*" in *"supabase status"*) echo 'SECRET_KEY="kq7marker"' ;; *"flutter test"*) echo "00:05 +3 -1: /work/test/integration/a_test.dart: t [E]"; echo "00:05 +3 -1: Some tests failed."; echo; echo "Failing tests:"; echo "  /work/test/integration/a_test.dart: t"; exit 1 ;; esac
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

# mask line before any log text; the health check removes its bucket after a failure
# PART A – health mask and group checks
WITH_INTEG=1 mkrepo 101 120
health 'false'
rc=0
(
  cd "$tmp/r" &&
  env OLD_APP_MODE=release OLD_APP_MIN=1 OLD_APP_RELEASE_BUILD=200 \
      GITHUB_ACTIONS=true OLD_APP_HEALTH_CMD="$tmp/health.sh" \
      OLD_APP_FRESH_CMD="$tmp/fresh.sh" OLD_APP_COMPOSE="$tmp/compose_fail.sh" \
      bash tool/old_app_check.sh >"$tmp/m.out" 2>"$tmp/m.err"
) || rc=$?
# m1: mask line in stderr
grep -qx "::add-mask::kq7marker" "$tmp/m.err" || fail "m1: mask line missing"

# run again, capture both streams
(
  cd "$tmp/r" &&
  env OLD_APP_MODE=release OLD_APP_MIN=1 OLD_APP_RELEASE_BUILD=200 \
      GITHUB_ACTIONS=true OLD_APP_HEALTH_CMD="$tmp/health.sh" \
      OLD_APP_FRESH_CMD="$tmp/fresh.sh" OLD_APP_COMPOSE="$tmp/compose_fail.sh" \
      bash tool/old_app_check.sh >"$tmp/m.all" 2>&1
) || rc=$?
mask=$(grep -n -x '::add-mask::kq7marker' "$tmp/m.all" | head -1 | cut -d: -f1 || true)
group=$(grep -n '^::group::' "$tmp/m.all" | head -1 | cut -d: -f1 || true)
err=$(grep -n -F '[E]' "$tmp/m.all" | head -1 | cut -d: -f1 || true)
[ -n "$mask" ] || fail "m2: mask line missing"
[ -n "$group" ] || fail "m2: group line missing"
[ -n "$err" ] || fail "m2: error line missing"
[ "$mask" -lt "$group" ] && [ "$mask" -lt "$err" ] || fail "m2: mask not before group and error"

# PART B – health bucket cleanup after failed upload/download
mkdir -p "$tmp/sbin"

cat <<'EOF' >"$tmp/sbin/docker"
#!/usr/bin/env bash
if [[ "$*" == ps\ -a* ]]; then
  echo "Up 1 hour (healthy)"
fi
exit 0
EOF

cat <<'EOF' >"$tmp/sbin/curl"
#!/usr/bin/env bash
echo "$*" >>"$CURL_LOG"
if [[ "$CURL_FAIL" == upload && "$*" == *"-X POST"* && "$*" == *"/storage/v1/object/"* ]]; then
  exit 22
fi
if [[ "$CURL_FAIL" == download && "$*" == *"/storage/v1/object/"* && "$*" != *"-X"* ]]; then
  exit 22
fi
exit 0
EOF

chmod +x "$tmp/sbin/docker" "$tmp/sbin/curl"

for mode in upload download; do
  rm -f "$tmp/curl.log"
  rc=0
  PATH="$tmp/sbin:$PATH" CURL_LOG="$tmp/curl.log" CURL_FAIL=$mode \
    HEALTH_PROJECT=stubp HEALTH_API_URL=http://stub HEALTH_KEY=kq7marker \
    HEALTH_TRIES=1 HEALTH_WAIT=0 bash "$repo/tool/stack_health.sh" >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "s-$mode: exit 0"
  grep -q -- "-X DELETE .*/storage/v1/object/health-check-" "$tmp/curl.log" || fail "s-$mode: object not deleted"
  grep -q -- "-X DELETE .*/storage/v1/bucket/health-check-" "$tmp/curl.log" || fail "s-$mode: bucket not deleted"
  if [ "$mode" = upload ]; then
    grep -q -- "-X POST .*/storage/v1/object/" "$tmp/curl.log" || fail "s-upload: POST not logged"
  fi
done


# every way a try can end without a real failure is ERROR (N1), a failed unpack too (N2)
cat > "$tmp/compose_seq.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Simulate various tool commands based on the input sequence.
# The sequence is provided in the environment variable SEQ,
# and the current command is passed as "$*".
# The script writes output to LOGD/unpacked and exits with the appropriate code.

case "$*" in
  *"supabase status"*)
    [ -z "${STATUS_FAIL:-}" ] || exit 1
    echo 'SECRET_KEY="kq7marker"'
    ;;
  *"pub get"*)
    [ -z "${PUB_FAIL:-}" ] || exit 1
    ;;
  *"flutter test"*)
    # Count the number of test files and record it.
    find "$TMPDIR" -name a_test.dart | wc -l | tr -d ' ' >> "$LOGD/unpacked"
    n=$(wc -l < "$LOGD/unpacked")
    read -ra m <<<"$SEQ"
    i=$((n - 1))
    [ "$i" -lt "${#m[@]}" ] || i=$((${#m[@]} - 1))
    f1='00:00 +0 -1: /workspace/test/integration/a_test.dart: t [E]'
    f2='00:00 +0 -1: Some tests failed.'
    case "${m[$i]}" in
      P)
        echo '00:00 +1: All tests passed!'
        exit 0
        ;;
      W)
        echo '00:00 +1 ~1: All tests passed!'
        exit 0
        ;;
      F)
        echo "$f1"
        echo "$f2"
        exit 1
        ;;
      D)
        echo "$f1"
        echo "$f2"
        exit 125
        ;;
      H)
        echo "$f1"
        echo "$f2"
        exit 137
        ;;
      E)
        echo "$f1"
        exit 1
        ;;
      K)
        echo 'Killed'
        exit 137
        ;;
      B)
        echo 'Building native assets failed'
        exit 1
        ;;
      S)
        exit 0
        ;;
      A)
        echo '00:00 +0 ~1: All tests skipped.'
        exit 0
        ;;
      T)
        echo '00:09 +0: X3: a phone that cannot save uses up no key, and the text goes once when saving works again - did not complete [E]'
        echo '00:09 +0: Some tests failed.'
        exit 1
        ;;
      N)
        echo 'No tests ran.'
        exit 79
        ;;
      *)
        echo "Unknown mode: ${m[$i]}"
        exit 1
        ;;
    esac
    ;;
esac
exit 0
EOF
chmod +x "$tmp/compose_seq.sh"

seqrun() { local seq=$1; shift; WITH_INTEG=1 mkrepo 101 120; health 'false'; rm -rf "$tmp/logd" "$tmp/td"; mkdir -p "$tmp/logd" "$tmp/td"; relreal OLD_APP_FRESH_CMD="$tmp/fresh.sh" OLD_APP_COMPOSE="$tmp/compose_seq.sh" SEQ="$seq" LOGD="$tmp/logd" TMPDIR="$tmp/td" "$@"; ncalls=0; [ ! -f "$tmp/logd/unpacked" ] || ncalls=$(wc -l < "$tmp/logd/unpacked" | tr -d ' '); }
stops() { eqv "$1-code" "$code" 1; noraise "$1"; has "$1" "ERROR v1.0.120+120"; }
for m in K B D H E S A N T; do seqrun "$m"; stops "n1-$m"; eqv "n1-$m-calls" "$ncalls" 2; eqv "n1-$m-fresh" "$(nfresh)" 1; done
for m in K B D; do seqrun "$m P"; eqv "n1-$m-then-pass-code" "$code" 0; noraise "n1-$m-then-pass"; done
seqrun W; eqv w-code "$code" 0; noraise w; has w "PASS v1.0.120+120"
seqrun F; eqv f-code "$code" 0; has f "raise_to=200"; if grep -qvx 1 "$tmp/logd/unpacked"; then fail disk; fi

shim() { rm -rf "$tmp/shim"; mkdir -p "$tmp/shim"; local real; real=$(command -v "$1"); printf '#!/usr/bin/env bash\nif %s; then exit 2; fi\nexec %s "$@"\n' "$2" "$real" > "$tmp/shim/$1"; chmod +x "$tmp/shim/$1"; }
shim mktemp '[[ "$*" == *-d* ]]'; seqrun P PATH="$tmp/shim:$PATH"; stops c-mktempdir
shim mktemp '[[ "$*" != *-d* ]]'; seqrun P PATH="$tmp/shim:$PATH"; stops c-mktempfile
shim find '[[ "$*" == *test/integration* ]]'; seqrun P PATH="$tmp/shim:$PATH"; stops c-find
shim git '[[ "$1" == archive ]]'; seqrun P PATH="$tmp/shim:$PATH"; stops c-archive
shim tar true; seqrun P PATH="$tmp/shim:$PATH"; stops n2-unpack; eqv n2-unpack-calls "$ncalls" 0
seqrun P PUB_FAIL=1; stops c-pubget
seqrun P STATUS_FAIL=1; stops c-key
seqrun P OLD_APP_RESET_CMD=false; stops c-reset

shim tar 'n=$(( $(cat "$TARN" 2>/dev/null || echo 0) + 1 )); echo $n > "$TARN"; [[ " $TAR_FAIL " == *" $n "* ]]'
rm -f "$tmp/tarn"; seqrun F PATH="$tmp/shim:$PATH" TARN="$tmp/tarn" TAR_FAIL="2"; eqv n2-fuf-code "$code" 0; has n2-fuf "raise_to=200"
rm -f "$tmp/tarn"; seqrun F PATH="$tmp/shim:$PATH" TARN="$tmp/tarn" TAR_FAIL="2 3"; eqv n2-fuu-code "$code" 1; noraise n2-fuu; [[ "$out" != *"then passed"* ]] || fail n2-fuu-passed

noquiet() { [ "$code" != 0 ] || fail "$1: exit 0"; noraise "$1"; [[ "$out" != *"no raise needed"* && "$out" != *"no build tags"* ]] || fail "$1: claims nothing to do (out: $out)"; }
shim git '[[ "$1 $2" == "tag -l" ]]'; seqrun F PATH="$tmp/shim:$PATH"; noquiet r-tags
shim sort 'true'; seqrun F PATH="$tmp/shim:$PATH"; noquiet r-sort
shim awk '[[ "$*" == *m=* ]]'; seqrun F PATH="$tmp/shim:$PATH"; noquiet r-awk
mkdir -p "$tmp/godir"; seqrun F GITHUB_OUTPUT="$tmp/godir"; [ "$code" != 0 ] || fail r-write

# a crashed git diff or ls-files stops the release; an empty list with a working git is a skip
shim git '[[ "$1" == diff ]]'; seqrun F PATH="$tmp/shim:$PATH" OLD_APP_BASE=HEAD
eqv git-diff-code "$code" 1; noraise git-diff; has git-diff "old app check: ERROR: git diff against HEAD failed"; eqv git-diff-calls "$ncalls" 0
[[ "$out" != *SKIPPED* ]] || fail git-diff-skipped
shim git '[[ "$1" == ls-files ]]'; seqrun F PATH="$tmp/shim:$PATH" OLD_APP_BASE=HEAD
eqv git-ls-code "$code" 1; noraise git-ls; has git-ls "old app check: ERROR: git ls-files failed"; eqv git-ls-calls "$ncalls" 0
[[ "$out" != *SKIPPED* ]] || fail git-ls-skipped
seqrun F OLD_APP_BASE=HEAD
eqv git-empty-code "$code" 0; noraise git-empty; has git-empty "old app check: SKIPPED (supabase/ unchanged against HEAD)"; eqv git-empty-calls "$ncalls" 0

[ "$fails" -eq 0 ] || { echo "old_app_health_test: $fails failed"; exit 1; }
echo "old_app_health_test: OK"
