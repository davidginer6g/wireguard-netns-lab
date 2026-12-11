#!/usr/bin/env bash

# Comprobar root
if [ "$EUID" -ne 0 ]; then
  echo "Error: Este script debe ejecutarse con sudo."
  exit 1
fi

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "NetSentinel Systemd] Preparando entorno de red..."
"$BASE_DIR/scripts/setup_network.sh" up

echo "[NetSentinel Systemd] Estableciendo túnel WireGuard..."
"$BASE_DIR/scripts/setup_vpn.sh"

echo "[NetSentinel Systemd] Verificando base de datos..."
python3 "$BASE_DIR/scripts/init_db.py"

echo "[NetSentinel Systemd] Iniciando agente de monitorización..."
exec python3 "$BASE_DIR/scripts/sentinel.py"
