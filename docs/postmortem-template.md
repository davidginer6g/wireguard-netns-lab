# Postmortem: <short title>

> Blameless format: describe what the *system and process* allowed to happen,
> not who made a mistake. Use it after a `make chaos-*` experiment or a real
> incident.

| Field | Value |
|---|---|
| Date (UTC) | YYYY-MM-DD |
| Author | |
| Severity | SEV-1 (tunnel down) · SEV-2 (degraded) · SEV-3 (minor) |
| Duration | first bad sample → first ONLINE sample |

## 1. Summary
What broke, for how long, what the impact was (2–3 sentences).

## 2. Impact
- Loss / latency observed (`samples` table): min, max, average.
- How many probes were DEGRADED or OFFLINE?

## 3. Timeline (UTC)
Take it from the `events` table:
`SELECT ts, old_status, new_status FROM events ORDER BY ts;`

| Time | Event |
|---|---|
| hh:mm:ss | Fault injected / trigger |
| hh:mm:ss | First DEGRADED/OFFLINE sample |
| hh:mm:ss | Detected (log line, alert) |
| hh:mm:ss | Fault removed |
| hh:mm:ss | Back ONLINE |

## 4. Detection
How long between the fault and the first non-ONLINE sample? Could
`NETPROBE_INTERVAL` or `NETPROBE_COUNT` detect it sooner? At what cost?

## 5. Root cause ("5 whys")
1. Why … ?
2. …

## 6. Resolution
Exact commands that restored the tunnel.

## 7. What went well / badly / where we got lucky

## 8. Action items
| Action | Type (prevent / detect / mitigate) | Done |
|---|---|---|
| | | [ ] |

## 9. Lessons learned

---

### Experiment ideas
- `make chaos-loss` with 5 %, 30 % and 90 %: which status do you get with
  `NETPROBE_COUNT=3`, and why does a small count misclassify partial loss?
- `docker exec wireguard-netns-lab-demo scripts/lab.sh chaos latency 1500`:
  no packet is dropped, so what does netprobe report, and why? (hint: `-W 1`)
- `make chaos-down`, then watch `handshake=` in the logs after `chaos-clear`.
