"""Health probes for the WireGuard tunnel.

Parsing is kept in pure functions (text in, values out) so it can be tested
with captured command output, without root or a real network.
"""

from __future__ import annotations

import asyncio
import logging
import re
from dataclasses import dataclass
from enum import StrEnum

log = logging.getLogger(__name__)

# iputils prints e.g. "6 packets transmitted, 4 received, 33.3333% packet loss"
_LOSS_RE = re.compile(r"([\d.]+)% packet loss")
# ... and "rtt min/avg/max/mdev = 0.056/0.082/0.094/0.015 ms"
_RTT_RE = re.compile(r"= [\d.]+/([\d.]+)/[\d.]+/[\d.]+ ms")


class Status(StrEnum):
    ONLINE = "ONLINE"  # every probe answered
    DEGRADED = "DEGRADED"  # some probes lost
    OFFLINE = "OFFLINE"  # nothing answered


@dataclass(frozen=True)
class PingResult:
    loss_pct: float
    avg_rtt_ms: float | None  # None when no reply was received

    @property
    def status(self) -> Status:
        if self.loss_pct == 0:
            return Status.ONLINE
        if self.loss_pct < 100:
            return Status.DEGRADED
        return Status.OFFLINE


OFFLINE_RESULT = PingResult(loss_pct=100.0, avg_rtt_ms=None)


def parse_ping(output: str) -> PingResult:
    """Extract packet loss and average RTT from iputils ping output."""
    loss = _LOSS_RE.search(output)
    if loss is None:
        return OFFLINE_RESULT
    rtt = _RTT_RE.search(output)
    return PingResult(
        loss_pct=float(loss.group(1)),
        avg_rtt_ms=float(rtt.group(1)) if rtt else None,
    )


def parse_handshake_age(output: str, now: float) -> int | None:
    """Seconds since the latest handshake from `wg show <if> latest-handshakes`.

    Output is one "<peer public key>\\t<unix time>" line per peer; a time of 0
    means no handshake yet. Returns the most recent handshake age, or None.
    """
    timestamps = []
    for line in output.splitlines():
        fields = line.split()
        if len(fields) == 2 and fields[1].isdigit() and int(fields[1]) > 0:
            timestamps.append(int(fields[1]))
    if not timestamps:
        return None
    return max(0, int(now - max(timestamps)))


async def _run(cmd: list[str], timeout: float) -> tuple[int, str]:
    """Run a command without a shell; return (exit code, stdout)."""
    proc = await asyncio.create_subprocess_exec(
        *cmd, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE
    )
    try:
        stdout, stderr = await asyncio.wait_for(proc.communicate(), timeout)
    except TimeoutError:
        proc.kill()
        await proc.wait()
        raise
    if proc.returncode != 0 and stderr:
        log.debug("%s exited %s: %s", cmd[0], proc.returncode, stderr.decode().strip())
    return proc.returncode or 0, stdout.decode()


def _in_namespace(namespace: str | None, cmd: list[str]) -> list[str]:
    return ["ip", "netns", "exec", namespace, *cmd] if namespace else cmd


async def probe_ping(namespace: str | None, target: str, count: int) -> PingResult:
    cmd = _in_namespace(
        namespace, ["ping", "-n", "-q", "-c", str(count), "-W", "1", "-i", "0.2", target]
    )
    try:
        _, output = await _run(cmd, timeout=count + 5)
    except (OSError, TimeoutError) as exc:
        log.error("ping failed to run: %s", exc)
        return OFFLINE_RESULT
    return parse_ping(output)


async def probe_handshake(namespace: str | None, interface: str, now: float) -> int | None:
    cmd = _in_namespace(namespace, ["wg", "show", interface, "latest-handshakes"])
    try:
        code, output = await _run(cmd, timeout=5)
    except (OSError, TimeoutError) as exc:
        log.error("wg failed to run: %s", exc)
        return None
    if code != 0:
        log.warning("wg show %s failed (exit %s)", interface, code)
        return None
    return parse_handshake_age(output, now)
