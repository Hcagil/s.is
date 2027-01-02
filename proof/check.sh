#!/usr/bin/env bash
# Reruns every proof and check under proof/ and exits non-zero when any
# result differs from the one written here. See proof/README.md.
#
# Tools: proverif (2.05) from PATH, else built with nix from $NIXPKGS (a
# nixpkgs checkout or tarball) or the nixpkgs flake; cargo; flutter and dart
# from PATH. Each step runs under a time and memory limit, one at a time.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
fail=0
t0=$(date +%s)

note() { printf '%s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }

PV=$(command -v proverif || true)
if [ -z "$PV" ]; then
  if [ -n "${NIXPKGS:-}" ]; then
    PV=$(nix build --no-link --print-out-paths -f "$NIXPKGS" proverif)/bin/proverif
  else
    PV=$(nix build --no-link --print-out-paths nixpkgs#proverif)/bin/proverif
  fi
fi

# pv MODEL "SWITCHES" "EXPECTED": EXPECTED is one letter per query, in order:
# t (proved), f (refuted, or a reachable sanity event).
pv() {
  local model=$1 switches=$2 want=$3 name got s
  name="$model ${switches:-(none)}"
  python3 proof/protocol/gen.py "proof/protocol/$model.pv" $switches > "$OUT/m.pv"
  s=$(date +%s)
  ( ulimit -v 6000000; timeout 600 "$PV" "$OUT/m.pv" ) > "$OUT/m.out" 2>&1 || true
  got=$(grep '^RESULT' "$OUT/m.out" | sed -e 's/.* is true\.$/t/' -e 's/.* is false\.$/f/' -e 's/^RESULT.*/?/' | tr -d '\n')
  if [ "$got" = "$want" ]; then
    note "ok   $name: $got ($(( $(date +%s) - s )) s)"
  else
    note "FAIL $name: got '$got', want '$want'"
    grep '^RESULT' "$OUT/m.out" || tail -5 "$OUT/m.out"
    fail=1
  fi
}

step "Layer 1: protocol models (ProVerif $("$PV" -help 2>&1 | head -1 | grep -o '[0-9.]*' | head -1))"
# olm.pv: 3 authenticity (text, file part, reaction), 3 secrecy, 3 sanity
pv olm "DIR FULL" ttttttfff
pv olm "" f                       # without the directory: the text leaks
pv olm "DIR FULL OLDAPPS" ftttttfff # an old app's text is bound to its id only
# megolm.pv: authenticity, sec0 (not handed, no history), sec1, sec2, 2 sanity
pv megolm "FULL ROSTER HIST" ttttff
pv megolm "FULL ROSTER NOHIST" tfftff # without the history rule
pv megolm "FULL HIST" tfffff       # without the roster rule
pv megolm "" fff
# peek.pv: in a known group, chat binding, sanity
pv peek "CHAT GROUPOLM" ttf
pv peek "CHAT" ftf
pv peek "GROUPOLM" tff

step "Layer 2: the app's Rust files, bounded checks"
( cd proof/rust && ulimit -v 8000000 && CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/rust/target}" \
    timeout 1500 nice cargo test --release -j 2 -- --nocapture 2>&1 ) > "$OUT/rust.out" || true
grep -E '^megolm index|^test result' "$OUT/rust.out" | head -5
if grep -q '^test result: ok. [1-9]' "$OUT/rust.out" && ! grep -q 'FAILED\|^error' "$OUT/rust.out"; then
  note "ok   $(grep -c '^test .* ok$' "$OUT/rust.out") checks"
else
  grep -E 'panicked|FAILED|^error' "$OUT/rust.out" | head -20; fail=1
fi

step "Layer 3: the app's Dart decisions on a played server"
( cd rust && CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/rust/target}" timeout 1500 nice cargo build --release -j 2 2>&1 | tail -1 )
for f in proof/dart/explore_test.dart test/features/chat/locked_played_server_test.dart \
         test/features/chat/locked_misplaced_copy_test.dart \
         test/features/crypto/data/peek_played_server_test.dart; do
  if ( ulimit -v 12000000; PROOF_DEPTH="${PROOF_DEPTH:-2}" timeout 900 flutter test --no-pub -j 1 "$f" ) > "$OUT/dart.out" 2>&1; then
    note "ok   $f $(grep -o 'explored.*invariant' "$OUT/dart.out" || true)"
  else
    note "FAIL $f"; grep -E '^  [a-z].*: |\[E\]|Error' "$OUT/dart.out" | head -20; fail=1
  fi
  grep '^seen:' "$OUT/dart.out" || true
done
# Three-step slices for the rules that need a step before and after
SLICES="ben compares codes with ana/ana has a new phone/ben sends in c1|ben compares codes with ana/ana has a new phone/ben sends in g1|ben sends in g1/server removes ana from the group/ben sends in g1|ben sends in c1/server lists no keys for ana/ben sends in c1|ben sends in c1/server lists c1 as the system chat/ben sends in c1|ben sends in g1/server says the group is not locked/ben sends in g1|ben compares codes with ana/ana has a new phone/ana writes to ben"
if ( ulimit -v 12000000; PROOF_DEPTH=3 PROOF_ONLY="$SLICES" timeout 900 flutter test --no-pub -j 1 proof/dart/explore_test.dart ) > "$OUT/dart.out" 2>&1; then
  note "ok   three-step slices $(grep -o 'explored.*invariant' "$OUT/dart.out" || true)"
else
  note "FAIL three-step slices"; grep -E '^  [a-z].*: ' "$OUT/dart.out" | head -10; fail=1
fi
if dart analyze proof/dart test/support/real_phone.dart > "$OUT/an.out" 2>&1; then note "ok   dart analyze"; else cat "$OUT/an.out"; fail=1; fi
if bash tool/check_pattern.sh > "$OUT/cp.out" 2>&1; then note "ok   layer rules"; else tail -5 "$OUT/cp.out"; fail=1; fi

step "done in $(( $(date +%s) - t0 )) s"
exit $fail
