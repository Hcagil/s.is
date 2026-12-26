#!/usr/bin/env bash
# tool/old_app_check.sh: a broken test environment never raises the oldest allowed build.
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

# Helpers (copy exactly)
mkstub() { rm -rf "$tmp/out"; mkdir -p "$tmp/out"; printf '#!/usr/bin/env bash\necho "$2" >> "%s/calls"\n[ -f "%s/out/$2" ] && cat "%s/out/$2"\nrc=$(cat "%s/out/$2.rc" 2>/dev/null || echo 0)\nexit $rc\n' "$tmp" "$tmp" "$tmp" "$tmp" > "$tmp/stub.sh"; chmod +x "$tmp/stub.sh"; }
setout() { local tag=$1 rc=$2; shift 2; printf '%s\n' "$@" > "$tmp/out/$tag"; echo "$rc" > "$tmp/out/$tag.rc"; }
# rel <ENV=val...>: release-mode run; sets $out $code $go (the GITHUB_OUTPUT file text) and $ncalls (how many replays ran)
rel() { rm -f "$tmp/go"; run OLD_APP_MODE=release GITHUB_OUTPUT="$tmp/go" "$@"; go=$(cat "$tmp/go" 2>/dev/null || true); ncalls=0; [ -f "$tmp/calls" ] && ncalls=$(wc -l < "$tmp/calls" | tr -d ' '); return 0; }
noraise() { [[ "$out" != *"raise_to="* ]] || fail "$1: stdout has raise_to= (out: $out)"; [[ "$go" != *"raise_to="* ]] || fail "$1: GITHUB_OUTPUT has raise_to (go: $go)"; }
efail() { echo "00:05 +3 -1: /work/test/integration/$1: some test [E]"; }
failtag() { setout "$1" 1 "$(efail x_test.dart)"; }   # replay of that tag fails (exit 1)
addmig() { ( cd "$tmp/r"; mkdir -p supabase/migrations; printf '%s\n' "$2" > "supabase/migrations/$1"; git add -A; git commit -qm "mig $1" ); }
mkfresh() { rm -f "$tmp/fresh.log" "$tmp/main.txt"; printf '#!/usr/bin/env bash\necho x >> "%s/fresh.log"\n%s\n' "$tmp" "${1:-true}" > "$tmp/fresh.sh"; chmod +x "$tmp/fresh.sh"; }
nfresh() { [ -f "$tmp/fresh.log" ] && wc -l < "$tmp/fresh.log" | tr -d ' ' || echo 0; }
ntag() { grep -c -F -x -- "$1" "$tmp/calls" || true; }
go_rel() { rel OLD_APP_MIN=1 OLD_APP_RELEASE_BUILD="$1" OLD_APP_FRESH_CMD="$tmp/fresh.sh" OLD_APP_MAIN_RESULTS="$tmp/main.txt"; }

# a1
mkrepo 101 110 641; mkstub; mkfresh
failtag v1.0.641+641
echo 'PASS v1.0.641+641 (1426s)' > "$tmp/main.txt"
go_rel 700
eqv a1-code "$code" 0
noraise a1
has a1 "NO RAISE"
has a1 "WARNING: old app raise:"
eqv a1-nfresh "$(nfresh)" 0
eqv a1-ntag "$(ntag v1.0.641+641)" 1

# a2
mkrepo 101 641; mkstub; mkfresh
failtag v1.0.641+641
echo 'PASS v1.0.641+6410 (10s)' > "$tmp/main.txt"
go_rel 700
eqv a2-code "$code" 0
has a2 "raise_to=700"
eqv a2-nfresh "$(nfresh)" 1

# a3
mkrepo 101 6410; mkstub; mkfresh
failtag v1.0.6410+6410
echo 'PASS v1.0.641+641 (10s)' > "$tmp/main.txt"
go_rel 7000
has a3 "raise_to=7000"

# a4
mkrepo 101 641; mkstub; mkfresh
failtag v1.0.641+641
echo 'EXPECTED BREAK v1.0.641+641 (9s)' > "$tmp/main.txt"
go_rel 700
has a4 "raise_to=700"

# a5
mkrepo 101 641; mkstub; mkfresh
failtag v1.0.641+641
echo 'FAIL v1.0.641+641 (9s)' > "$tmp/main.txt"
go_rel 700
has a5 "raise_to=700"

# a6
mkrepo 101 641; mkstub; mkfresh
failtag v1.0.641+641
go_rel 700
has a6 "raise_to=700"

# a7
mkrepo 101 641; mkstub; mkfresh
failtag v1.0.641+641
: > "$tmp/main.txt"
go_rel 700
has a7 "raise_to=700"

# b1
mkrepo 101 110 120; mkstub; mkfresh 'echo 0 > "$(dirname "$0")/out/v1.0.120+120.rc"'
failtag v1.0.120+120
go_rel 200
eqv b1-code "$code" 0
noraise b1
has b1 "NO RAISE"
has b1 "WARNING: old app raise:"
eqv b1-nfresh "$(nfresh)" 1
eqv b1-ntag "$(ntag v1.0.120+120)" 2
# a newest build that is not proven broken no longer ends the search, so the oldest build 101 is replayed too
eqv b1-ncalls "$ncalls" 3

# b2
mkrepo 101 110 120; mkstub; mkfresh
failtag v1.0.120+120
go_rel 200
eqv b2-code "$code" 0
has b2 "raise_to=200"
eqv b2-nfresh "$(nfresh)" 1
eqv b2-ntag "$(ntag v1.0.120+120)" 2

# b3
mkrepo 101 110 120; mkstub; mkfresh 'exit 1'
failtag v1.0.120+120
go_rel 200
eqv b3-code "$code" 1
noraise b3
has b3 "ERROR"

# b4
mkrepo 101 110 120; mkstub; mkfresh 'echo 0 > "$(dirname "$0")/out/v1.0.120+120.rc"'
setout v1.0.120+120 2 "error"
go_rel 200
eqv b4-code "$code" 0
noraise b4
eqv b4-nfresh "$(nfresh)" 1

# b5
mkrepo 101 110 120; mkstub; mkfresh
setout v1.0.120+120 2 "error"
go_rel 200
eqv b5-code "$code" 1
noraise b5

for i in 1 2 3 4 5 6 7 8; do
  build=$((630+i))
  mkrepo 101 110 $build
  mkstub
  mkfresh
  case "$i" in
    1) files=(sticker_create_test.dart) ;;
    2) files=(sticker_repository_test.dart) ;;
    3) files=(photo_album_seam_test.dart) ;;
    4) files=(photo_client_id_test.dart) ;;
    5) files=(file_messages_seam_test.dart) ;;
    6) files=(file_client_id_test.dart) ;;
    7) files=(attachment_integration_test.dart) ;;
    8) files=(sticker_create_test.dart photo_album_seam_test.dart file_messages_seam_test.dart) ;;
  esac
  lines=()
  for f in "${files[@]}"; do
    lines+=("$(efail "$f")")
  done
  setout "v1.0.$build+$build" 1 "${lines[@]}"
  echo "PASS v1.0.$build+$build (1426s)" > "$tmp/main.txt"
  go_rel 700
  eqv "g$i-code" "$code" 0
  noraise "g$i"
  has "g$i" "NO RAISE"
done

# decision table: every try sequence x main result x position of the judged build
seqstub() {
  rm -rf "$tmp/out" "$tmp/n"
  mkdir -p "$tmp/out"
  cat > "$tmp/stub.sh" <<EOF
#!/usr/bin/env bash
t="$tmp"
EOF
  cat >> "$tmp/stub.sh" <<'EOF'
tag=$2
echo "$tag" >> "$t/calls"
n=$(grep -c -F -x -- "$tag" "$t/calls")
if [ ! -f "$t/out/$tag" ]; then
  exit 0
fi
s=$(cat "$t/out/$tag")
c=${s:n-1:1}
case "$c" in
  P) exit 0 ;;
  F) echo "00:05 +3 -1: /work/test/integration/x_test.dart: some test [E]"; exit 1 ;;
  E) echo error; exit 2 ;;
  *) echo "STUB: too many calls for $tag"; exit 99 ;;
esac
EOF
  chmod +x "$tmp/stub.sh"
}

seq_for() {
  printf '%s' "$2" > "$tmp/out/$1"
}

cell() {
  local id=$1
  local pos=$2
  local letters=$3
  local main=$4
  local end=$5
  local tries=$6

  mkrepo 101 110 120
  seqstub
  mkfresh

  local judged
  if [ "$pos" = newest ]; then
    judged=v1.0.120+120
  elif [ "$pos" = oldest ]; then
    judged=v1.0.101+101
  else
    judged=v1.0.110+110
    seq_for v1.0.101+101 FF
  fi
  seq_for "$judged" "$letters"

  if [ "$main" = yes ]; then
    echo "PASS $judged (1426s)" > "$tmp/main.txt"
  fi

  go_rel 200

  local warn="${end#"${end%+warn}"}"
  end="${end%+warn}"

  case "$end" in
    STOP) eqv "$id-code" "$code" 1; noraise "$id" ;;
    NONE) eqv "$id-code" "$code" 0; noraise "$id" ;;
    *) eqv "$id-code" "$code" 0
       grep -qx "raise_to=$end" <<<"$go" || fail "$id: no raise_to=$end (go: $go out: $out)" ;;
  esac

  eqv "$id-tries" "$(ntag "$judged")" "$tries"

  if [ "$warn" = +warn ]; then
    has "$id" "NO RAISE for this build: $judged"
  else
    [[ "$out" != *"NO RAISE for this build:"* ]] || fail "$id: unexpected warning"
  fi

  local want=$((tries-1))
  if [ "$pos" = middle ]; then
    want=$tries
  fi
  eqv "$id-fresh" "$(nfresh)" "$want"
}

while read -r letters main n o m tries; do
  cell "$letters-$main-newest" newest "$letters" "$main" "$n" "$tries"
  cell "$letters-$main-oldest" oldest "$letters" "$main" "$o" "$tries"
  cell "$letters-$main-middle" middle "$letters" "$main" "$m" "$tries"
done <<'TABLE'
P no NONE NONE 110 1
EP no NONE NONE 110 2
FP no NONE+warn NONE+warn 110+warn 2
FF no 200 110 120 2
EE no STOP STOP STOP 2
EFF no 200 110 120 3
FEF no 200 110 120 3
EFP no NONE+warn NONE+warn 110+warn 3
FEP no NONE+warn NONE+warn 110+warn 3
EFE no STOP STOP STOP 3
FEE no STOP STOP STOP 3
P yes NONE NONE 110 1
EP yes NONE NONE 110 2
F yes NONE+warn NONE+warn 110+warn 1
EF yes NONE+warn NONE+warn 110+warn 2
EE yes STOP STOP STOP 2
TABLE

# named cases
named() {  # args: id s120 s101 s110 fresh mode want_code want_raise n120 n110
  local id s120 s101 s110 fresh mode want_code want_raise n120 n110; id=$1; s120=$2; s101=$3; s110=$4; fresh=$5; mode=$6; want_code=$7; want_raise=$8; n120=$9; n110=${10}
  mkrepo 101 110 120; seqstub
  if [[ "$fresh" == fail2 ]]; then
    mkfresh 'exit 1'
  elif [[ "$fresh" == fail3 ]]; then
    mkfresh 'n=$(wc -l < "$(dirname "$0")/fresh.log"); [ "$n" -lt 2 ]'
  else
    mkfresh
  fi
  if [[ "$s120" != - ]]; then seq_for v1.0.120+120 "$s120"; fi
  if [[ "$s101" != - ]]; then seq_for v1.0.101+101 "$s101"; fi
  if [[ "$s110" != - ]]; then seq_for v1.0.110+110 "$s110"; fi
  if [[ "$mode" == main ]]; then
    echo 'PASS v1.0.120+120 (1426s)' > "$tmp/main.txt"
  fi
  if [[ "$mode" == nofresh ]]; then
    rel OLD_APP_MIN=1 OLD_APP_RELEASE_BUILD=200
  else
    go_rel 200
  fi
  eqv "$id-code" "$code" "$want_code"
  if [[ "$want_raise" == - ]]; then
    noraise "$id"
  else
    grep -qx "raise_to=$want_raise" <<<"$go" || fail "$id: no raise_to=$want_raise (go: $go out: $out)"
  fi
  if [[ "$n120" != - ]]; then
    eqv "$id-n120" "$(ntag v1.0.120+120)" "$n120"
  fi
  if [[ "$n110" != - ]]; then
    eqv "$id-n110" "$(ntag v1.0.110+110)" "$n110"
  fi
}

named n-error-fail-main-pass EF - - ok main 0 - 2 -
has n-error-fail-main-pass "NO RAISE"
named n-newest-contradicted-oldest-broken FP FF - ok plain 0 110 2 1
eqv n-newest-contradicted-order "$(paste -sd' ' "$tmp/calls")" "v1.0.120+120 v1.0.120+120 v1.0.101+101 v1.0.101+101 v1.0.110+110"
named n-oldest-broken-middle-flaky - FF FP ok plain 0 110 1 2
named n-both-not-proven FP FP - ok plain 0 - 2 0
named n-fresh-fails-before-try-2 FF - - fail2 plain 1 - 1 -
named n-fresh-fails-before-try-3 EFF - - fail3 plain 1 - 2 -
named n-nofresh-P - - - ok nofresh 0 - - -
named n-nofresh-F F - - ok nofresh 0 200 1 -
named n-nofresh-E E - - ok nofresh 1 - 1 -

# killed for time while searching: nothing is raised
# test/tool/zz_kill_block.sh
# This test verifies that when the check is killed after the newest build is already proven broken,
# no raise_to is emitted.

mkrepo 101 110 120
mkfresh

rm -f "$tmp/go" "$tmp/calls"

cat > "$tmp/stub.sh" <<'EOF'
#!/usr/bin/env bash
echo "$2" >> "$CALLS"
if [ "$2" = v1.0.110+110 ]; then
  sleep 30
fi
if [ "$2" = v1.0.120+120 ]; then
  exit 0
fi
echo "00:05 +3 -1: /work/test/integration/x_test.dart: some test [E]"
exit 1
EOF
chmod +x "$tmp/stub.sh"

code=0
out=$(
  cd "$tmp/r" && \
  env CALLS="$tmp/calls" \
      OLD_APP_REPLAY="$tmp/stub.sh" \
      OLD_APP_MODE=release \
      OLD_APP_MIN=1 \
      OLD_APP_RELEASE_BUILD=200 \
      OLD_APP_FRESH_CMD="$tmp/fresh.sh" \
      GITHUB_OUTPUT="$tmp/go" \
  timeout -k 1s 8s bash tool/old_app_check.sh 2>&1
) || code=$?

eqv k-code "$code" 124
grep -qF v1.0.110+110 "$tmp/calls" || fail "k: the middle build was never replayed, the kill came too early (out: $out)"
eqv k-n101 "$(ntag v1.0.101+101)" 2
! grep -q raise_to "$tmp/go" 2>/dev/null || fail "k: raise_to written before the kill"
[[ "$out" != *"raise_to="* ]] || fail "k: raise_to on stdout (out: $out)"

[ "$fails" -eq 0 ] || { echo "old_app_veto_test: $fails failed"; exit 1; }
echo "old_app_veto_test: OK"
