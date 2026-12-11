#!/usr/bin/env bash

if [ "$EUID" -ne 0 ]; then
  echo "Error: Debe ejecutarse con sudo."
  exit 1
fi

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ALPHA_PRIV=$(cat "$BASE_DIR/keys/alpha_private.key")
ALPHA_PUB=$(cat "$BASE_DIR/keys/alpha_public.key")
BETA_PRIV=$(cat "$BASE_DIR/keys/beta_private.key")
BETA_PUB=$(cat "$BASE_DIR/keys/beta_public.key")

echo "Configurando interfaz WireGuard en node-alpha..."
ip netns exec node-alpha ip link add dev wg0 type wireguard
ip netns exec node-alpha ip addr add 10.200.0.1/24 dev wg0
ip netns exec node-alpha wg set wg0 \
    private-key <(echo "$ALPHA_PRIV") \
    peer "$BETA_PUB" \
    allowed-ips 10.200.0.2/32 \
    endpoint 10.0.0.2:51820
ip netns exec node-alpha ip link set wg0 up

echo "Configurando interfaz WireGuard en node-beta..."
ip netns exec node-beta ip link add dev wg0 type wireguard
ip netns exec node-beta ip addr add 10.200.0.2/24 dev wg0
ip netns exec node-beta wg set wg0 \
    private-key <(echo "$BETA_PRIV") \
    listen-port 51820 \
    peer "$ALPHA_PUB" \
    allowed-ips 10.200.0.1/32
ip netns exec node-beta ip link set wg0 up

echo "Túnel WireGuard (wg0) establecido entre 10.200.0.1 <-> 10.200.0.2"
