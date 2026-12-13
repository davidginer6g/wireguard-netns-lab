#!/usr/bin/env bash
# Static checks of the systemd units without installing anything:
#   - systemd-analyze verify: syntax, referenced files, dependencies
#   - systemd-analyze security: sandboxing score (0 = best, 10 = worst)
#
# wg-lab.service cannot use mount-namespace sandboxing (see the comment in
# the unit), so its accepted score is higher than netprobe.service's.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fakeroot="$(mktemp -d)"
trap 'rm -rf "$fakeroot"' EXIT
FAILURES=0

make -s -C "$ROOT" install DESTDIR="$fakeroot" >/dev/null
mkdir -p "$fakeroot/usr/lib/systemd/system" "$fakeroot/usr/bin"
cp /usr/lib/systemd/system/*.target "$fakeroot/usr/lib/systemd/system/"
# netprobe.service runs /usr/bin/python3; verify only checks that an
# executable exists there, so a stub is enough (a symlink to the real one
# would resolve inside --root and loop).
printf '#!/bin/sh\n' > "$fakeroot/usr/bin/python3"
chmod +x "$fakeroot/usr/bin/python3"

systemd-analyze verify --root="$fakeroot" \
    "$fakeroot/etc/systemd/system/wg-lab.service" \
    "$fakeroot/etc/systemd/system/netprobe.service"
echo "ok   - systemd-analyze verify"

# Args: unit max_score
check_score() {
    local score
    score=$(systemd-analyze security --offline=yes --root="$fakeroot" "$1" |
        sed -n 's/.*Overall exposure level for .*: \([0-9.]*\).*/\1/p')
    if awk -v s="$score" -v max="$2" 'BEGIN { exit !(s <= max) }'; then
        echo "ok   - $1 exposure ${score} <= $2"
    else
        echo "FAIL - $1 exposure ${score} > $2"
        FAILURES=$((FAILURES + 1))
    fi
}

check_score netprobe.service 5.0
check_score wg-lab.service 7.5

exit $(( FAILURES > 0 ))
