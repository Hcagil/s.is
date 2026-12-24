#!/usr/bin/env bash
# The release failed: "failed to bind host port for 0.0.0.0:54322 ... address already in use".
# The runner gives outgoing connections ports 32768-60999; reserved ports are not given out automatically.
# https://docs.kernel.org/networking/ip-sysctl.html
set -euo pipefail

if [ "${1:-}" = "--self-test" ]; then
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  printf 'port = 54321\nshadow_port = 54320\n# smtp_port = 54325\n# port = 587\ninspector_port = 8083\n' > "$T/c"
  run() { RESERVE_PORTS_CONFIG="$T/c" RESERVE_PORTS_FILE="$T/f" "$0" >/dev/null; }
  echo > "$T/f"; run; [ "$(cat "$T/f")" = 8083,54320,54321 ] || { echo "self-test FAIL: empty" >&2; exit 1; }
  echo 1000-1002 > "$T/f"; run; [ "$(cat "$T/f")" = 1000-1002,8083,54320,54321 ] || { echo "self-test FAIL: append" >&2; exit 1; }
  echo 'host = "x"' > "$T/c"; if run 2>/dev/null; then echo "self-test FAIL: no port" >&2; exit 1; fi
  echo "self-test ok"; exit 0
fi

conf="${RESERVE_PORTS_CONFIG:-$(dirname "$0")/../supabase/config.toml}"
file="${RESERVE_PORTS_FILE:-/proc/sys/net/ipv4/ip_local_reserved_ports}"
ports=$(sed -nE 's/^[[:space:]]*([a-z_]*_)?port[[:space:]]*=[[:space:]]*([0-9]+).*/\2/p' "$conf" | sort -un | paste -sd, -)
[ -n "$ports" ] || { echo "reserve_db_ports: no port in $conf" >&2; exit 1; }
old=$(cat "$file")
new="${old:+$old,}$ports"
if [ -w "$file" ]; then printf '%s\n' "$new" >"$file"; else printf '%s\n' "$new" | sudo tee "$file" >/dev/null; fi
now=$(cat "$file")
# The kernel reads the list back as ranges (e.g. 54320-54324,54327), so check port by port.
IFS=',' read -ra PORTS <<< "$ports"
for p in "${PORTS[@]}"; do
  found=false
  IFS=',' read -ra ITEMS <<< "$now"
  for item in "${ITEMS[@]}"; do
    if (( p >= ${item%-*} && p <= ${item#*-} )); then found=true; break; fi
  done
  $found || { echo "reserve_db_ports: port $p not reserved ($now)" >&2; exit 1; }
done
echo "reserved ports: $ports (was: ${old:-empty}; now: $now)"
