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
echo 'PASS v1.0.6410+6410 (10s)' > "$tmp/main.txt"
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
eqv b1-ncalls "$ncalls" 2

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

[ "$fails" -eq 0 ] || { echo "old_app_veto_test: $fails failed"; exit 1; }
echo "old_app_veto_test: OK"
