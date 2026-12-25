#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
guard=$PWD/tool/check_vmservice_list.sh
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

fresh() {
  rm -rf "$tmp/r"
  mkdir -p "$tmp/r/test/a" "$tmp/r/tool"
  cat >"$tmp/r/test/a/tagged_test.dart" <<'EOF'
@Tags(['vmservice'])
void main() {}
EOF
  cat >"$tmp/r/test/plain_test.dart" <<'EOF'
void main() {}
EOF
  cat >"$tmp/r/tool/vmservice_tests.txt" <<'EOF'
test/a/tagged_test.dart
EOF
}

green() {
  local case=$1
  if "$guard" "$tmp/r" >"$tmp/out" 2>&1; then
    echo "green $case"
  else
    echo "red $case"
    cat "$tmp/out"
    fail "$case failed"
  fi
}

red() {
  local case=$1
  if "$guard" "$tmp/r" >"$tmp/out" 2>&1; then
    echo "green $case"
    fail "$case should have failed"
  else
    echo "red $case"
  fi
}

# 1 unchanged -> green
fresh
green "1 unchanged"

# 2 a second file test/b_test.dart tagged @Tags(['vmservice']) not in the list -> red
fresh
cat >"$tmp/r/test/b_test.dart" <<'EOF'
@Tags(['vmservice'])
void main() {}
EOF
red "2 second file not listed"

# 3 the list has an extra line test/gone_test.dart and no such file -> red
fresh
echo "test/gone_test.dart" >>"$tmp/r"/tool/vmservice_tests.txt
red "3 extra line no file"

# 4 the list has an extra line test/plain_test.dart (file exists but needs no VM service) -> red
fresh
echo "test/plain_test.dart" >>"$tmp/r"/tool/vmservice_tests.txt
red "4 extra line plain test"

# 5 tool/vmservice_tests.txt is empty (: > file) while the tagged file exists -> red
fresh
: >"$tmp/r"/tool/vmservice_tests.txt
red "5 empty list"

# 6 tool/vmservice_tests.txt is empty AND test/a/tagged_test.dart is removed -> red
fresh
rm "$tmp/r"/test/a/tagged_test.dart
: >"$tmp/r"/tool/vmservice_tests.txt
red "6 empty list and file removed"

# 7 tool/vmservice_tests.txt is deleted -> red
fresh
rm "$tmp/r"/tool/vmservice_tests.txt
red "7 list deleted"

# 8 a file test/c_test.dart containing two lines: @Tags([kTag]) and void main() { vmServiceConnectUri('ws://x'); } not in the list -> red
fresh
cat >"$tmp/r/test/c_test.dart" <<'EOF'
@Tags([kTag])
void main() { vmServiceConnectUri('ws://x'); }
EOF
red "8 vmServiceConnectUri not listed"

# 9 the same file test/c_test.dart added to the list -> green
fresh
cat >"$tmp/r/test/c_test.dart" <<'EOF'
@Tags([kTag])
void main() { vmServiceConnectUri('ws://x'); }
EOF
echo "test/c_test.dart" >>"$tmp/r"/tool/vmservice_tests.txt
green "9 vmServiceConnectUri listed"

# 10 a tagged file with double quotes @Tags(["vmservice"]) not listed -> red
fresh
cat >"$tmp/r/test/d_test.dart" <<'EOF'
@Tags(["vmservice"])
void main() {}
EOF
red "10 double quotes tag not listed"

# Last: run "$guard" "$PWD" (the real repository) and fail unless it exits 0.
if "$guard" "$PWD" >"$tmp/out" 2>&1; then
  echo "check vmservice list: OK"
else
  echo "check vmservice list: FAILED"
  cat "$tmp/out"
  exit 1
fi
