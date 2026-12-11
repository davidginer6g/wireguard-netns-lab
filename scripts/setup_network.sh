#!/usr/bin/env bash

# Asegurar que se ejecuta como root
if [ "$EUID" -ne 0 ]; then
  echo "Error: Este script debe ejecutarse con sudo."
  exit 1
fi

ACTION=${1:-up}

if [ "$ACTION" == "up" ]; then
    echo "Creando topología de red aislada..."

    # 1. Crear los dos namespaces (los dos "servidores" virtuales)
    ip netns add node-alpha
    ip netns add node-beta

    # 2. Crear el cable virtual (veth pair)
    ip link add veth-alpha type veth peer name veth-beta

    # 3. Mover cada extremo del cable a su correspondiente namespace
    ip link set veth-alpha netns node-alpha
    ip link set veth-beta netns node-beta

    # 4. Configurar IP y levantar interfaz en node-alpha
    ip netns exec node-alpha ip addr add 10.0.0.1/24 dev veth-alpha
    ip netns exec node-alpha ip link set veth-alpha up
    ip netns exec node-alpha ip link set lo up

    # 5. Configurar IP y levantar interfaz en node-beta
    ip netns exec node-beta ip addr add 10.0.0.2/24 dev veth-beta
    ip netns exec node-beta ip link set veth-beta up
    ip netns exec node-beta ip link set lo up

    echo "Topología levantada:"
    echo "   • node-alpha -> 10.0.0.1"
    echo "   • node-beta  -> 10.0.0.2"

elif [ "$ACTION" == "down" ]; then
    echo "Limpiando namespaces y red..."
    ip netns del node-alpha 2>/dev/null
    ip netns del node-beta 2>/dev/null
    echo "Red eliminada correctamente."
else
    echo "Uso: sudo $0 {up|down}"
    exit 1
fi
