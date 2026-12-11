#!/usr/bin/env bash
# End-to-end test of the real lab: namespaces, veth, WireGuard and fault
# injection, checked with netprobe's exit code (0 ONLINE, 1 DEGRADED,
# 2 OFFLINE). Runs inside the privileged lab container (make test-integration),
# never on the host directly.
set -euo pipefail

LAB=/opt/wireguard-netns-lab/scripts/lab.sh
NETPROBE_DB="$(mktemp -d)/netprobe.db"
export NETPROBE_DB
FAILURES=0

check() {
    local description=$1 expected=$2 actual=$3
    if [[ $expected == "$actual" ]]; then
        echo "ok   - $description"
    else
        echo "FAIL - $description (expected '$expected', got '$actual')"
        FAILURES=$((FAILURES + 1))
    fi
}

# netprobe --once exit code; 10 pings so partial loss is clearly visible.
probe() {
    local code=0
    python3 -m netprobe --once --count "${1:-3}" --log-level WARNING >/dev/null 2>&1 || code=$?
    echo "$code"
}

sql() { python3 -c "import sqlite3,sys; print(sqlite3.connect(sys.argv[1]).execute(sys.argv[2]).fetchone()[0])" "$NETPROBE_DB" "$1"; }

echo "# up (twice: must be idempotent)"
"$LAB" up 2>/dev/null
"$LAB" up 2>/dev/null
check "two namespaces exist" 2 "$(ip netns list | grep -cE '^wg-(alpha|beta)')"
private_key=$(ip netns exec wg-alpha wg show wg0 private-key)
check "private key never written to disk" 0 "$(grep -rlF "$private_key" /run /tmp /etc /opt /root 2>/dev/null | wc -l)"
check "private key kept across a second up" "$private_key" "$(ip netns exec wg-alpha wg show wg0 private-key)"
check "tunnel is ONLINE" 0 "$(probe)"

echo "# chaos: 300 ms latency"
"$LAB" chaos latency 300 2>/dev/null
probe >/dev/null
rtt=$(sql "SELECT CAST(avg_rtt_ms AS INTEGER) FROM samples ORDER BY id DESC LIMIT 1")
check "latency visible in RTT (>= 300 ms)" yes "$( (( rtt >= 300 )) && echo yes || echo "no (${rtt} ms)")"

echo "# chaos: 50% packet loss"
"$LAB" chaos clear 2>/dev/null
"$LAB" chaos loss 50 2>/dev/null
# With 20 pings at 50% loss, all-or-nothing has probability ~2e-6.
check "partial loss is DEGRADED, not OFFLINE" 1 "$(probe 20)"

echo "# chaos: tunnel down"
"$LAB" chaos clear 2>/dev/null
"$LAB" chaos down 2>/dev/null
check "tunnel down is OFFLINE" 2 "$(probe)"

echo "# recovery"
"$LAB" chaos clear 2>/dev/null
check "tunnel back ONLINE after clear" 0 "$(probe)"
check "status changes recorded in order" "ONLINE,DEGRADED,OFFLINE,ONLINE" \
    "$(sql 'SELECT group_concat(new_status) FROM (SELECT new_status FROM events ORDER BY id)')"

echo "# down (twice: must be idempotent)"
"$LAB" down 2>/dev/null
"$LAB" down 2>/dev/null
check "namespaces removed" 0 "$(ip netns list | grep -cE '^wg-(alpha|beta)' || true)"

if (( FAILURES > 0 )); then
    echo "# ${FAILURES} check(s) failed"
    exit 1
fi
echo "# all checks passed"
