# Runbook — wireguard-netns-lab

## Install on a real host (optional; the Docker demo is enough to learn)

Requirements: Linux with the WireGuard kernel module (any kernel >= 5.6),
`iproute2`, `wireguard-tools`, `iputils-ping`, Python >= 3.11, systemd.

```bash
sudo make install                      # /opt, /etc/wireguard-netns-lab, units
sudoedit /etc/wireguard-netns-lab/lab.env   # optional: change addresses/interval
sudo systemctl daemon-reload
sudo systemctl enable --now netprobe.service   # also starts wg-lab.service
```

The lab only creates namespaces, virtual interfaces and private addresses;
it does not touch the host's own network, firewall or routes.

## Daily checks

```bash
systemctl status wg-lab.service netprobe.service
journalctl -u netprobe.service -f                  # live samples
sudo ip netns list                                 # wg-alpha, wg-beta
sudo /opt/wireguard-netns-lab/scripts/lab.sh status
sudo sqlite3 /var/lib/netprobe/netprobe.db \
  "SELECT ts, old_status, new_status FROM events ORDER BY ts DESC LIMIT 10;"
```

## Fault injection on a host

```bash
sudo /opt/wireguard-netns-lab/scripts/lab.sh chaos latency 300
sudo /opt/wireguard-netns-lab/scripts/lab.sh chaos loss 30
sudo /opt/wireguard-netns-lab/scripts/lab.sh chaos down
sudo /opt/wireguard-netns-lab/scripts/lab.sh chaos clear
```

## Troubleshooting

| Symptom | Likely cause | Check / fix |
|---|---|---|
| `must run as root` | lab.sh needs CAP_NET_ADMIN + CAP_SYS_ADMIN | run with sudo, or use the container |
| `Error: Unknown device type` on `type wireguard` | WireGuard module missing | `sudo modprobe wireguard`; kernel >= 5.6 |
| `fopen: Permission denied` from `wg` | AppArmor profile for `/usr/bin/wg` (Ubuntu) blocks key files outside `/etc/wireguard` | this project never uses key files; if you changed lab.sh, keep the pipe `<(wg genkey)` |
| Namespaces listed but `Peer netns reference is invalid` | A mount-namespace sandbox (`ProtectSystem=` etc.) was added to `wg-lab.service` | remove it (see the comment in the unit) |
| netprobe OFFLINE, `handshake=never` | Tunnel never established | `lab.sh status`; `ip netns exec wg-alpha wg show` (peer, endpoint, allowed ips) |
| netprobe DEGRADED without chaos | Host under heavy load | check `tc qdisc show` for leftovers: `lab.sh chaos clear` |
| `netprobe.service` restarting in a loop | wg-lab failed, or Python < 3.11 | `journalctl -u wg-lab -u netprobe -n 50` |

## Uninstall

```bash
sudo make uninstall          # stops units (lab.sh down runs), removes /opt files
sudo systemctl daemon-reload
# kept: /etc/wireguard-netns-lab and /var/lib/netprobe — delete manually if wanted
```
