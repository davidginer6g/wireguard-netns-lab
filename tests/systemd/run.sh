#!/usr/bin/env bash
# Boot systemd in a privileged container, start netprobe.service (which
# pulls in wg-lab.service) and check that both units behave as documented.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NAME="wgl-systemd-test-$$"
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

in_box() { docker exec "$NAME" "$@"; }

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT

docker build -q -f "$ROOT/tests/systemd/Dockerfile" -t wgl-systemd-test "$ROOT" >/dev/null
docker run -d --name "$NAME" --privileged --cgroupns=private --network none \
    --tmpfs /run --tmpfs /run/lock wgl-systemd-test >/dev/null

# Wait for systemd to finish booting.
for _ in $(seq 1 30); do
    state=$(in_box systemctl is-system-running 2>/dev/null || true)
    [[ $state == running || $state == degraded ]] && break
    sleep 1
done
echo "# systemd state: $state"

in_box systemctl start netprobe.service
sleep 4
check "wg-lab.service pulled in and active" active "$(in_box systemctl is-active wg-lab.service || true)"
check "netprobe.service active" active "$(in_box systemctl is-active netprobe.service || true)"
check "namespaces visible outside the unit" 2 "$(in_box ip netns list | grep -cE '^wg-(alpha|beta)' || true)"
check "netprobe reports ONLINE in the journal" yes \
    "$(in_box journalctl -u netprobe.service --no-pager | grep -c 'status=ONLINE' >/dev/null && echo yes || echo no)"
check "database in StateDirectory" yes \
    "$(in_box test -s /var/lib/netprobe/netprobe.db && echo yes || echo no)"

in_box systemctl stop wg-lab.service
sleep 1
check "stopping the lab also stops the probe (PartOf=)" inactive "$(in_box systemctl is-active netprobe.service || true)"
check "namespaces removed by ExecStop" 0 "$(in_box ip netns list | grep -cE '^wg-(alpha|beta)' || true)"

if (( FAILURES > 0 )); then
    echo "# journal of the failed run:"
    in_box journalctl -u wg-lab.service -u netprobe.service --no-pager | tail -30
    exit 1
fi
echo "# all checks passed"
