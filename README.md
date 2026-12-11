# 📡 NetSentinel Engine

> **Zero-Trust Network Mesh Orchestrator & Telemetry Daemon**  
> *Una solución nativa en Linux para la emulación de redes aisladas, túneles VPN cifrados con WireGuard y monitorización asíncrona en Python.*

![Linux](https://img.shields.io/badge/Linux-Kernel_Networking-orange?logo=linux)
![Python](https://img.shields.io/badge/Python-3.10+-blue?logo=python)
![WireGuard](https://img.shields.io/badge/VPN-WireGuard-red?logo=wireguard)
![SQLite](https://img.shields.io/badge/Database-SQLite3-lightgrey?logo=sqlite)
![Systemd](https://img.shields.io/badge/Daemon-Systemd-brightgreen?logo=systemd)

---

## 🏛️ Arquitectura del Sistema

NetSentinel utiliza primitivas nativas del Kernel de Linux para simular una infraestructura de red multired aislada sin sobrecarga de virtualización pesada.

```text
[ Sistema Host (Ubuntu) ]
┌─────────────────────────────────────────────────────────────────────────┐
│  [ Namespace: node-alpha ]                   [ Namespace: node-beta ]   │
│  ┌──────────────────────┐                    ┌──────────────────────┐   │
│  │ wg0: 10.200.0.1      │ ══════════════════ │ wg0: 10.200.0.2      │   │
│  │ (WireGuard Interface)│  Túnel Cifrado VPN │ (WireGuard Interface)│   │
│  └──────────┬───────────┘ (Sobre 10.0.0.0/24)└──────────┬───────────┘   │
│             │ veth-alpha                        veth-beta  │            │
└─────────────┼──────────────────────────────────────────────┼────────────┘
              │                                              │
              └──────────────── (Cable Virtual) ─────────────┘
                                       │
                                       ▼
                       [ Python Async Sentinel Agent ]
                                       │
                                       ▼
                          [ SQLite DB: sentinel.db ]