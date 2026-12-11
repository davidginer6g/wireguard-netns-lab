#!/usr/bin/env bash
# Demo container: build the lab, then run netprobe until the container stops.
set -euo pipefail

lab=/opt/wireguard-netns-lab/scripts/lab.sh
"$lab" up

python3 -m netprobe &
probe_pid=$!

# "docker stop" sends SIGTERM: stop the probe, then tear the lab down.
shutdown() {
    kill -TERM "$probe_pid" 2>/dev/null || true
    wait "$probe_pid" || true
    "$lab" down
    exit 0
}
trap shutdown TERM INT

wait "$probe_pid"
