#!/usr/bin/env python3
import asyncio
import re
import sqlite3
import os
import sys
from datetime import datetime

DB_PATH = os.path.join(os.path.dirname(__file__), "..", "db", "sentinel.db")

async def probe_ping(target_ip: str, count: int = 3):
    """Ejecuta ping asíncrono y parsea latencia RTT y pérdida de paquetes."""
    cmd = ["ip", "netns", "exec", "node-alpha", "ping", "-c", str(count), "-W", "2", target_ip]
    try:
        proc = await asyncio.create_subprocess_exec(
            *cmd, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE
        )
        stdout, _ = await proc.communicate()
        output = stdout.decode()

        if proc.returncode != 0 and not output:
            return {"status": "OFFLINE", "latency": None, "loss": 100.0}

        # Parsear % de pérdida
        loss_match = re.search(r"(\d+)% packet loss", output)
        packet_loss = float(loss_match.group(1)) if loss_match else 100.0

        # Parsear RTT promedio (min/avg/max/mdev)
        rtt_match = re.search(r"rtt [^=]+=\s*[\d\.]+/([\d\.]+)/", output)
        latency = float(rtt_match.group(1)) if rtt_match else None

        status = "ONLINE" if packet_loss == 0 else ("DEGRADED" if packet_loss < 100 else "OFFLINE")
        return {"status": status, "latency": latency, "loss": packet_loss}

    except Exception as e:
        return {"status": "OFFLINE", "latency": None, "loss": 100.0, "error": str(e)}

async def probe_wireguard(interface: str = "wg0"):
    """Obtiene los segundos desde el último handshake de WireGuard."""
    cmd = ["ip", "netns", "exec", "node-alpha", "wg", "show", interface, "latest-handshakes"]
    try:
        proc = await asyncio.create_subprocess_exec(
            *cmd, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE
        )
        stdout, _ = await proc.communicate()
        output = stdout.decode().strip()

        if not output:
            return None

        # Formato de salida: <public_key> \t <epoch_timestamp>
        parts = output.split()
        if len(parts) >= 2:
            handshake_ts = int(parts[1])
            if handshake_ts == 0:
                return None
            now_ts = int(datetime.now().timestamp())
            return max(0, now_ts - handshake_ts)
        return None
    except Exception:
        return None

def record_metrics(target_ip: str, ping_res: dict, wg_handshake: int):
    """Guarda las métricas en la base de datos SQLite."""
    conn = sqlite3.connect(DB_PATH)
    cursor = conn.cursor()
    cursor.execute(
        """
        INSERT INTO network_audit (target_ip, status, latency_ms, packet_loss_pct, last_handshake_sec)
        VALUES (?, ?, ?, ?, ?)
        """,
        (target_ip, ping_res["status"], ping_res["latency"], ping_res["loss"], wg_handshake)
    )
    conn.commit()
    conn.close()

async def audit_loop(target_ip: str = "10.200.0.2", interval_sec: int = 5):
    """Bucle principal de auditoría periódica."""
    print(f"NetSentinel Agent iniciado. Auditando nodo {target_ip} cada {interval_sec}s...")
    
    while True:
        ping_task = probe_ping(target_ip)
        wg_task = probe_wireguard("wg0")

        ping_res, wg_handshake = await asyncio.gather(ping_task, wg_task)

        # Imprimir en terminal
        ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        lat_str = f"{ping_res['latency']:.2f}ms" if ping_res['latency'] is not None else "N/A"
        hs_str = f"{wg_handshake}s ago" if wg_handshake is not None else "Never"
        
        print(f"[{ts}] Status: {ping_res['status']} | Latency: {lat_str} | Loss: {ping_res['loss']}% | WG Handshake: {hs_str}")

        # Persistir
        record_metrics(target_ip, ping_res, wg_handshake)

        await asyncio.sleep(interval_sec)

if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--once":
        # Modo ejecución única (ideal para tests)
        asyncio.run(audit_loop(interval_sec=0))
    else:
        try:
            asyncio.run(audit_loop())
        except KeyboardInterrupt:
            print("\nNetSentinel Agent detenido.")