"""netprobe: measure a WireGuard tunnel and record its health in SQLite.

    python -m netprobe            # probe every --interval seconds until stopped
    python -m netprobe --once     # probe once; exit 0 ONLINE, 1 DEGRADED, 2 OFFLINE

Every option can also be set with an environment variable (NETPROBE_*).
"""

from __future__ import annotations

import argparse
import asyncio
import contextlib
import logging
import os
import signal
from pathlib import Path

from netprobe.probes import Status, probe_handshake, probe_ping
from netprobe.storage import Storage, utc_now

log = logging.getLogger("netprobe")

# Same convention as Nagios-style health checks: 0 OK, 1 WARNING, 2 CRITICAL.
EXIT_CODES = {Status.ONLINE: 0, Status.DEGRADED: 1, Status.OFFLINE: 2}


def _default_db() -> str:
    # systemd sets STATE_DIRECTORY when the unit uses StateDirectory=.
    state_dir = os.environ.get("STATE_DIRECTORY", "/var/lib/netprobe")
    return os.environ.get("NETPROBE_DB", f"{state_dir}/netprobe.db")


def _positive_int(value: str) -> int:
    number = int(value)
    if number < 1:
        raise argparse.ArgumentTypeError("must be >= 1")
    return number


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    env = os.environ.get
    parser = argparse.ArgumentParser(prog="netprobe", description=__doc__.splitlines()[0])
    parser.add_argument(
        "--target",
        default=env("NETPROBE_TARGET", "10.200.0.2"),
        help="IP to ping through the tunnel (default: %(default)s)",
    )
    parser.add_argument(
        "--namespace",
        default=env("NETPROBE_NAMESPACE", "wg-alpha"),
        help="network namespace to probe from; empty for none (default: %(default)s)",
    )
    parser.add_argument(
        "--interface",
        default=env("NETPROBE_INTERFACE", "wg0"),
        help="WireGuard interface (default: %(default)s)",
    )
    parser.add_argument(
        "--interval",
        type=_positive_int,
        default=env("NETPROBE_INTERVAL", "5"),
        help="seconds between probes (default: %(default)s)",
    )
    parser.add_argument(
        "--count",
        type=_positive_int,
        default=env("NETPROBE_COUNT", "3"),
        help="pings per probe (default: %(default)s)",
    )
    parser.add_argument(
        "--retention-days",
        type=_positive_int,
        default=env("NETPROBE_RETENTION_DAYS", "7"),
        help="delete samples older than this (default: %(default)s)",
    )
    parser.add_argument(
        "--db", type=Path, default=_default_db(), help="SQLite file (default: %(default)s)"
    )
    parser.add_argument(
        "--log-level",
        default=env("NETPROBE_LOG_LEVEL", "INFO"),
        choices=["DEBUG", "INFO", "WARNING", "ERROR"],
    )
    parser.add_argument("--once", action="store_true", help="probe once and exit")
    return parser.parse_args(argv)


async def run_once(args: argparse.Namespace, storage: Storage) -> Status:
    now = utc_now()
    ping, handshake_age = await asyncio.gather(
        probe_ping(args.namespace or None, args.target, args.count),
        probe_handshake(args.namespace or None, args.interface, now.timestamp()),
    )
    status = ping.status
    previous = storage.last_status(args.target)

    storage.record_sample(now, args.target, status, ping.loss_pct, ping.avg_rtt_ms, handshake_age)
    if status != previous:
        storage.record_event(now, args.target, previous, status)
        level = logging.INFO if status is Status.ONLINE else logging.WARNING
        log.log(level, "status change: %s -> %s", previous or "UNKNOWN", status)

    rtt = f"{ping.avg_rtt_ms:.2f}ms" if ping.avg_rtt_ms is not None else "n/a"
    age = f"{handshake_age}s" if handshake_age is not None else "never"
    log.info(
        "target=%s status=%s loss=%.1f%% rtt=%s handshake=%s",
        args.target,
        status,
        ping.loss_pct,
        rtt,
        age,
    )
    return status


async def run_forever(args: argparse.Namespace, storage: Storage) -> None:
    stop = asyncio.Event()
    loop = asyncio.get_running_loop()
    # systemd stops services with SIGTERM; Ctrl+C sends SIGINT.
    for sig in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(sig, stop.set)

    log.info(
        "probing %s every %ss from namespace %s",
        args.target,
        args.interval,
        args.namespace or "(host)",
    )
    while not stop.is_set():
        await run_once(args, storage)
        purged = storage.purge_older_than(args.retention_days, utc_now())
        if purged:
            log.info("retention: deleted %d old samples", purged)
        # Sleep for the interval, but wake up at once if a stop signal arrives.
        with contextlib.suppress(TimeoutError):
            await asyncio.wait_for(stop.wait(), timeout=args.interval)
    log.info("stopped")


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    # No timestamps: journald (or docker logs) already adds them.
    logging.basicConfig(level=args.log_level, format="%(levelname)s %(name)s: %(message)s")
    storage = Storage(args.db)
    try:
        if args.once:
            return EXIT_CODES[asyncio.run(run_once(args, storage))]
        asyncio.run(run_forever(args, storage))
        return 0
    finally:
        storage.close()


if __name__ == "__main__":
    raise SystemExit(main())
