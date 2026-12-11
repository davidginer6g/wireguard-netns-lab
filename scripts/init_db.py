import sqlite3
import os

DB_PATH = os.path.join(os.path.dirname(__file__), "..", "db", "sentinel.db")

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS network_audit (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
    target_ip TEXT NOT NULL,
    status TEXT NOT NULL,          -- 'ONLINE' | 'OFFLINE' | 'DEGRADED'
    latency_ms REAL,               -- RTT medio en milisegundos
    packet_loss_pct REAL,          -- % de pérdida de paquetes
    last_handshake_sec INTEGER     -- Segundos desde el último handshake WireGuard
);

CREATE TABLE IF NOT EXISTS system_events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
    event_type TEXT NOT NULL,      -- 'INFO' | 'WARNING' | 'CRITICAL'
    message TEXT NOT NULL
);
"""

def init_db():
    os.makedirs(os.path.dirname(DB_PATH), exist_ok=True)
    conn = sqlite3.connect(DB_PATH)
    cursor = conn.cursor()
    cursor.executescript(SCHEMA_SQL)
    conn.commit()
    conn.close()
    print(f"Base de datos inicializada correctamente en: {DB_PATH}")

if __name__ == "__main__":
    init_db()