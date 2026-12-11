# wireguard-netns-lab

[![CI](https://github.com/davidginer6g/wireguard-netns-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/davidginer6g/wireguard-netns-lab/actions/workflows/ci.yml)

A WireGuard lab built from Linux kernel primitives: two network namespaces
act as two hosts, a veth pair is the cable between them, and a WireGuard
tunnel runs on top. `netprobe`, a small Python agent, pings through the
tunnel and records **ONLINE / DEGRADED / OFFLINE** in SQLite. `tc netem`
injects latency, packet loss or an outage so you can watch the probe react.

Everything runs in one privileged container — no VMs, nothing changed on
your host network. It is a learning lab for Linux networking and failure
testing, not a VPN product.

## Architecture

```mermaid
flowchart LR
    subgraph container["Privileged container (or a host with systemd)"]
        subgraph A["netns wg-alpha"]
            wgA["wg0<br/>10.200.0.1"]
            vA["veth-alpha<br/>10.0.0.1<br/>(tc netem here)"]
        end
        subgraph B["netns wg-beta"]
            wgB["wg0<br/>10.200.0.2"]
            vB["veth-beta<br/>10.0.0.2"]
        end
        vA <-- "virtual cable (underlay)" --> vB
        wgA <-. "encrypted UDP 51820 (overlay)" .-> wgB
        probe["netprobe<br/>(Python asyncio)"] -- "ip netns exec wg-alpha ping 10.200.0.2<br/>wg show wg0 latest-handshakes" --> A
        probe --> db[("SQLite<br/>samples · events")]
    end
```

Status rules for each probe (default 3 pings):

| Packet loss | Status | `--once` exit code |
|---|---|---|
| 0 % | ONLINE | 0 |
| 1–99 % | DEGRADED | 1 |
| 100 % | OFFLINE | 2 |

## Quick start

Requirements: Docker, GNU make, a Linux host with the WireGuard kernel
module (standard on kernels >= 5.6).

```bash
make demo           # build the image, start the lab + netprobe
make logs           # one line every 5 s: status, loss, RTT, handshake age
make chaos-loss     # drop 30 % of packets  → DEGRADED (most probes)
make chaos-latency  # add 200 ms            → higher RTT, still ONLINE
make chaos-down     # tunnel interface down → OFFLINE
make chaos-clear    # back to ONLINE
make status         # addresses, injected faults, WireGuard state, ping
make down           # stop; the lab is torn down cleanly
```

Example output:

```text
INFO netprobe: target=10.200.0.2 status=ONLINE loss=0.0% rtt=0.09ms handshake=3s
WARNING netprobe: status change: ONLINE -> DEGRADED
INFO netprobe: target=10.200.0.2 status=DEGRADED loss=33.3% rtt=0.11ms handshake=8s
```

Running on a real host with systemd (`wg-lab.service` + `netprobe.service`)
is described in [docs/runbook.md](docs/runbook.md).

## Configuration

Template: [.env.example](.env.example). Nothing in it is secret.

| Variable | Default | Purpose |
|---|---|---|
| `NS_A`, `NS_B` | `wg-alpha`, `wg-beta` | namespace names |
| `UNDERLAY_A`, `UNDERLAY_B` | `10.0.0.1`, `10.0.0.2` | addresses on the veth cable |
| `TUNNEL_A`, `TUNNEL_B` | `10.200.0.1`, `10.200.0.2` | addresses inside the tunnel |
| `WG_IFACE`, `WG_PORT` | `wg0`, `51820` | WireGuard interface and UDP port |
| `NETPROBE_TARGET` | `10.200.0.2` | IP pinged through the tunnel |
| `NETPROBE_NAMESPACE` | `wg-alpha` | namespace the probe runs from |
| `NETPROBE_INTERVAL` / `NETPROBE_COUNT` | `5` / `3` | seconds between probes / pings per probe |
| `NETPROBE_RETENTION_DAYS` | `7` | samples older than this are deleted |
| `NETPROBE_DB` | `$STATE_DIRECTORY/netprobe.db` | SQLite file |

Every `NETPROBE_*` variable is also a command-line flag:
`python3 -m netprobe --help`.

## How it works

- **`scripts/lab.sh up`** creates both namespaces, the veth pair (each end
  created directly inside its namespace), the WireGuard interfaces and the
  peers. Every step checks before it acts, so `up` and `down` can run any
  number of times.
- **Keys never touch the disk.** `wg genkey` is piped straight into the
  kernel (`wg set wg0 private-key <(wg genkey)`) and the public key is read
  back with `wg show wg0 public-key`. `lab.sh down` deletes the namespaces,
  which destroys the keys. The integration test greps the filesystem to
  prove no private key was written.
- **netprobe** runs `ping` and `wg show … latest-handshakes` concurrently
  (asyncio), parses their output with pure functions, stores one sample per
  probe and one event per status change, and handles SIGTERM for a clean
  stop under systemd or Docker.
- **Faults** are `tc qdisc … netem` rules on `veth-alpha` (latency, loss) or
  `ip link set wg0 down` (outage).

## systemd units

| Unit | Role | `systemd-analyze security` |
|---|---|---|
| `wg-lab.service` | `Type=oneshot` + `RemainAfterExit`: `lab.sh up` on start, `lab.sh down` on stop | 6.3 (limited on purpose, see below) |
| `netprobe.service` | `Requires=`/`After=`/`PartOf=wg-lab.service`, `StateDirectory=netprobe`, restart on failure | 3.9 |

The original single unit ran a shell script from a home directory as root,
with no sandboxing (9.4 UNSAFE).

## Testing

| Command | What it checks |
|---|---|
| `make lint` | shellcheck, ruff (lint + format), actionlint |
| `make secrets` | gitleaks over the whole git history |
| `make test` | pytest: ping/handshake parsing with real captured output, storage, CLI and exit codes |
| `make test-integration` | real namespaces + WireGuard in a container: keys never on disk, latency visible, loss → DEGRADED, down → OFFLINE, recovery, exact event sequence, clean teardown |
| `make test-systemd` | boots systemd in a container and runs the real units (dependencies, StateDirectory, ExecStop) |
| `make verify-units` | `systemd-analyze verify` + maximum exposure scores |
| `make check` | everything (what CI runs) |

## Design decisions

| Decision | Why | Alternatives considered |
|---|---|---|
| Network namespaces + veth | Real kernel networking, starts in milliseconds, no VM | VMs with Vagrant (heavier, slower); Docker networks (hide the plumbing you want to learn) |
| Keys generated at runtime, never stored | Nothing secret to leak or commit; a lab does not need stable identities | Key files in `keys/` (the original: secrets on disk, blocked by AppArmor on Ubuntu) |
| `wg set` + `ip` instead of `wg-quick` | Every step is visible; `wg-quick` also touches routes and DNS on the host | `wg-quick` with config files |
| Python standard library only | Nothing to install; asyncio runs both probes at once | `scapy`/`icmplib` (raw sockets, extra dependency) |
| SQLite | One file, transactional, SQL to query events | CSV (no queries), PostgreSQL (overkill for one probe) |
| Loss-based status | Simple and explainable | Latency thresholds / jitter (next improvement) |
| Two units instead of one script | The lab and the probe have different lifecycles and privileges | One unit running everything as root (the original) |
| No mount sandboxing on `wg-lab.service` | `ip netns add` publishes namespaces as bind mounts in `/run/netns`; inside a private mount namespace they would be invisible to everything else (verified: "Peer netns reference is invalid") | `ProtectSystem=strict` (breaks the lab) |

## Limitations

- Both "hosts" share one kernel: no real link physics, CPU or clock skew.
- With 3 pings per probe, light loss is often reported as ONLINE and heavy
  loss as OFFLINE; raise `NETPROBE_COUNT` for finer resolution.
- Latency is not part of the status, and very high latency looks like an
  outage: with 1500 ms of injected delay ping stops waiting (`-W 1`) and
  the probe reports OFFLINE (verified with the demo).
- With 30 % loss and 3 pings the status flaps between DEGRADED and ONLINE;
  there is no smoothing (e.g. "N bad probes in a row").
- No alerting: status changes are logged and stored, not sent anywhere.
- Needs a privileged container (or root): it creates network devices.

## Troubleshooting

See [docs/runbook.md](docs/runbook.md#troubleshooting). Most common:

- `Unknown device type` → the host has no WireGuard module (`modprobe wireguard`).
- `make demo` fails with permission errors → Docker must allow `--privileged`.
- Status stuck DEGRADED → leftover fault: `make chaos-clear`.

## Postmortem

After a chaos experiment, fill in
[docs/postmortem-template.md](docs/postmortem-template.md).

## Repository layout

```text
scripts/lab.sh              lab lifecycle and fault injection
src/netprobe/probes.py      ping / handshake probes and their parsers
src/netprobe/storage.py     SQLite samples and events
src/netprobe/__main__.py    CLI, loop, signals, exit codes
systemd/                    wg-lab.service, netprobe.service
Dockerfile, docker/         demo / test image and its entrypoint
tests/                      pytest, lab integration, systemd-in-container
docs/                       runbook, postmortem template
```

## License

[MIT](LICENSE)
