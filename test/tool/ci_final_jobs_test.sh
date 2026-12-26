#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
wf=.github/workflows/ci.yml
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
# job <job id> <script out> <job text out>
job() {
  awk -v j="  $1:" '$0==j{f=1;print;next} f && /^  [A-Za-z0-9_-]+:$/{exit} f' "$wf" > "$3"
  awk 'index($0,"- name: Require every part"){found=1;next}
    found && !inrun && /^ *run: \|/ {inrun=1; match($0,/^ */); ind=RLENGTH; next}
    inrun { if ($0 ~ /^ *$/) {print ""; next} match($0,/^ */); if (RLENGTH<=ind) exit; if (!body) body=RLENGTH; print substr($0,body+1) }' "$3" > "$2"
  [ -s "$2" ] || fail "job $1: step not found"
  grep -qxF '    if: always()' "$3" || fail "job $1 does not always run"
}
has() { grep -qF -- "$2" "$1" || fail "missing line: $2"; }
job android "$tmp/a.sh" "$tmp/a.yml"
job database "$tmp/d.sh" "$tmp/d.yml"
has "$tmp/a.yml" 'needs: [changes, android-tests, android-build]'
has "$tmp/a.yml" 'CHANGES: ${{ needs.changes.result }}'
has "$tmp/a.yml" 'APP: ${{ needs.changes.outputs.app }}'
has "$tmp/a.yml" 'TESTS: ${{ needs.android-tests.result }}'
has "$tmp/a.yml" 'BUILD: ${{ needs.android-build.result }}'
has "$tmp/d.yml" 'needs: [changes, database-tests, old-app]'
has "$tmp/d.yml" 'CHANGES: ${{ needs.changes.result }}'
has "$tmp/d.yml" 'DATABASE: ${{ needs.changes.outputs.database }}'
has "$tmp/d.yml" 'SERVER: ${{ needs.changes.outputs.supabase }}'
has "$tmp/d.yml" 'TESTS: ${{ needs.database-tests.result }}'
has "$tmp/d.yml" 'OLD_APP: ${{ needs.old-app.result }}'

# good <filter> <result>: 0 = this part is fine, 1 = bad, 2 = not decided
good() {
  case "$2" in
    success) [ -n "$1" ] || return 2 ;;
    skipped) [ "$1" = false ] || return 1 ;;
    *) return 1 ;;
  esac
}
# expect <CHANGES> <filter1> <result1> <filter2> <result2>: prints green, red or open
expect() {
  [ "$1" = success ] || { echo red; return; }
  local a=0 b=0
  good "$2" "$3" || a=$?
  good "$4" "$5" || b=$?
  if [ $a = 1 ] || [ $b = 1 ]; then echo red; elif [ $a = 2 ] || [ $b = 2 ]; then echo open; else echo green; fi
}

results=(success failure cancelled skipped)
answers=(true false "")
asserted=0 open=0 bad=0

# Android loop
for c in "${results[@]}"; do
  for app in "${answers[@]}"; do
    for t in "${results[@]}"; do
      for b in "${results[@]}"; do
        want=$(expect "$c" "$app" "$t" "$app" "$b")
        got=green
        CHANGES="$c" APP="$app" TESTS="$t" BUILD="$b" bash -e "$tmp/a.sh" >/dev/null 2>&1 || got=red
        if [ "$want" = open ]; then
          open=$((open+1))
        else
          asserted=$((asserted+1))
          if [ "$got" != "$want" ]; then
            bad=$((bad+1))
            echo "$c $app $t $app $b" "want=$want got=$got"
          fi
        fi
      done
    done
  done
done

# Database loop
for c in "${results[@]}"; do
  for db in "${answers[@]}"; do
    for sv in "${answers[@]}"; do
      for t in "${results[@]}"; do
        for o in "${results[@]}"; do
          want=$(expect "$c" "$db" "$t" "$sv" "$o")
          got=green
          CHANGES="$c" DATABASE="$db" SERVER="$sv" TESTS="$t" OLD_APP="$o" bash -e "$tmp/d.sh" >/dev/null 2>&1 || got=red
          if [ "$want" = open ]; then
            open=$((open+1))
          else
            asserted=$((asserted+1))
            if [ "$got" != "$want" ]; then
              bad=$((bad+1))
              echo "$c $db $t $sv $o" "want=$want got=$got"
            fi
          fi
        done
      done
    done
  done
done

[ $((asserted+open)) = 768 ] || fail "not all combinations ran"
[ $bad = 0 ] || fail "$bad wrong"
echo "ci final jobs: OK $asserted asserted, $open open"
