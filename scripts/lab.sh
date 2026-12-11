#!/usr/bin/env bash
# wireguard-netns-lab: two isolated "hosts" (network namespaces) joined by a
# virtual cable (veth pair), with a WireGuard tunnel on top.
#
#   lab.sh up                 create everything (safe to run again)
#   lab.sh down               delete everything (safe to run again)
#   lab.sh status             show addresses, tunnel state and a ping
#   lab.sh chaos latency [ms] add delay on the cable      (default 200)
#   lab.sh chaos loss [pct]   drop packets on the cable   (default 30)
#   lab.sh chaos down         take the tunnel interface down
#   lab.sh chaos clear        remove all injected faults
#
# Requires root (CAP_NET_ADMIN + CAP_SYS_ADMIN), iproute2 and wireguard-tools.
# Settings can be overridden with environment variables (see .env.example).

set -Eeuo pipefail

NS_A="${NS_A:-wg-alpha}"
NS_B="${NS_B:-wg-beta}"
VETH_A="${VETH_A:-veth-alpha}"
VETH_B="${VETH_B:-veth-beta}"
UNDERLAY_A="${UNDERLAY_A:-10.0.0.1}"
UNDERLAY_B="${UNDERLAY_B:-10.0.0.2}"
TUNNEL_A="${TUNNEL_A:-10.200.0.1}"
TUNNEL_B="${TUNNEL_B:-10.200.0.2}"
WG_IFACE="${WG_IFACE:-wg0}"
WG_PORT="${WG_PORT:-51820}"

log() { printf '[lab] %s\n' "$*" >&2; }
die() { log "ERROR: $*"; exit 1; }

trap 'log "ERROR: failed at line $LINENO: $BASH_COMMAND"' ERR

require_root() {
    (( EUID == 0 )) || die "must run as root (try: sudo $0 $*)"
    local tool
    for tool in ip wg tc ping; do
        command -v "$tool" >/dev/null || die "missing command: $tool"
    done
}

ns_exists() { [[ -e /run/netns/$1 ]]; }
link_exists() { ip -n "$1" link show "$2" >/dev/null 2>&1; }

ensure_netns() {
    ns_exists "$1" || { ip netns add "$1"; log "created namespace $1"; }
    ip -n "$1" link set lo up
}

ensure_veth() {
    if ! link_exists "$NS_A" "$VETH_A"; then
        # Create both ends directly inside their namespaces.
        ip link add "$VETH_A" netns "$NS_A" type veth peer name "$VETH_B" netns "$NS_B"
        log "created veth pair $VETH_A <-> $VETH_B"
    fi
    # "addr replace" adds the address or does nothing if it is already set.
    ip -n "$NS_A" addr replace "$UNDERLAY_A/24" dev "$VETH_A"
    ip -n "$NS_B" addr replace "$UNDERLAY_B/24" dev "$VETH_B"
    ip -n "$NS_A" link set "$VETH_A" up
    ip -n "$NS_B" link set "$VETH_B" up
}

# Create the WireGuard interface and give it a private key.
#
# The key goes from "wg genkey" to the kernel through a pipe (<(...)) and is
# never written to disk; the public key is read back from the interface.
# This also matters on Ubuntu, whose AppArmor profile for /usr/bin/wg only
# lets it read key files under /etc/wireguard/.
# Args: namespace tunnel_ip
ensure_wireguard() {
    local ns=$1 own_ip=$2
    if ! link_exists "$ns" "$WG_IFACE"; then
        ip -n "$ns" link add "$WG_IFACE" type wireguard
        log "created $WG_IFACE in $ns"
    fi
    if [[ $(ip netns exec "$ns" wg show "$WG_IFACE" private-key) == "(none)" ]]; then
        ip netns exec "$ns" wg set "$WG_IFACE" private-key <(wg genkey)
        log "generated WireGuard key for $ns (kept in kernel memory only)"
    fi
    ip netns exec "$ns" wg set "$WG_IFACE" listen-port "$WG_PORT"
    ip -n "$ns" addr replace "$own_ip/24" dev "$WG_IFACE"
}

public_key() { ip netns exec "$1" wg show "$WG_IFACE" public-key; }

# Args: namespace peer_namespace peer_tunnel_ip peer_underlay_ip
ensure_peer() {
    local ns=$1 peer_ns=$2 peer_ip=$3 peer_endpoint=$4
    ip netns exec "$ns" wg set "$WG_IFACE" \
        peer "$(public_key "$peer_ns")" \
        allowed-ips "$peer_ip/32" \
        endpoint "$peer_endpoint:$WG_PORT" \
        persistent-keepalive 25
    ip -n "$ns" link set "$WG_IFACE" up
}

cmd_up() {
    ensure_netns "$NS_A"
    ensure_netns "$NS_B"
    ensure_veth
    ensure_wireguard "$NS_A" "$TUNNEL_A"
    ensure_wireguard "$NS_B" "$TUNNEL_B"
    ensure_peer "$NS_A" "$NS_B" "$TUNNEL_B" "$UNDERLAY_B"
    ensure_peer "$NS_B" "$NS_A" "$TUNNEL_A" "$UNDERLAY_A"
    log "lab is up: $NS_A ($TUNNEL_A) <== WireGuard ==> $NS_B ($TUNNEL_B)"
}

cmd_down() {
    local ns
    # Deleting a namespace also destroys the interfaces inside it, and with
    # them the WireGuard private keys.
    for ns in "$NS_A" "$NS_B"; do
        if ns_exists "$ns"; then
            ip netns del "$ns"
            log "deleted namespace $ns"
        fi
    done
    log "lab is down"
}

cmd_status() {
    local ns
    for ns in "$NS_A" "$NS_B"; do
        ns_exists "$ns" || die "namespace $ns does not exist (run: $0 up)"
        echo "== $ns"
        ip -n "$ns" -brief address show
    done
    echo "== injected faults on $VETH_A"
    ip netns exec "$NS_A" tc qdisc show dev "$VETH_A" | grep netem || echo "none"
    echo "== WireGuard ($NS_A)"
    ip netns exec "$NS_A" wg show "$WG_IFACE"
    echo "== ping $TUNNEL_B through the tunnel"
    ip netns exec "$NS_A" ping -c 3 -W 1 -i 0.2 "$TUNNEL_B" | tail -n 2
}

# Faults are injected on the alpha end of the cable (egress from alpha).
cmd_chaos() {
    local mode=${1:-} value=${2:-}
    ns_exists "$NS_A" || die "lab is not up"
    case $mode in
        latency)
            value=${value:-200}
            [[ $value =~ ^[0-9]+$ ]] || die "latency must be milliseconds"
            ip netns exec "$NS_A" tc qdisc replace dev "$VETH_A" root netem delay "${value}ms"
            log "injected ${value} ms delay on $VETH_A"
            ;;
        loss)
            value=${value:-30}
            if [[ ! $value =~ ^[0-9]+$ ]] || (( value > 100 )); then
                die "loss must be 0-100"
            fi
            ip netns exec "$NS_A" tc qdisc replace dev "$VETH_A" root netem loss "${value}%"
            log "injected ${value}% packet loss on $VETH_A"
            ;;
        down)
            ip -n "$NS_A" link set "$WG_IFACE" down
            log "took $WG_IFACE down in $NS_A"
            ;;
        clear)
            ip netns exec "$NS_A" tc qdisc del dev "$VETH_A" root 2>/dev/null || true
            ip -n "$NS_A" link set "$WG_IFACE" up
            log "cleared injected faults"
            ;;
        *) die "usage: $0 chaos {latency [ms]|loss [pct]|down|clear}" ;;
    esac
}

main() {
    local command=${1:-}
    shift || true
    case $command in
        up | down | status | chaos) require_root "$command" ;;
        *) echo "usage: $0 {up|down|status|chaos ...}" >&2; exit 2 ;;
    esac
    "cmd_$command" "$@"
}

main "$@"
