# Lab image for the demo and the tests. It needs --privileged: creating
# network namespaces and WireGuard interfaces requires CAP_NET_ADMIN and
# CAP_SYS_ADMIN. The namespaces live inside the container and disappear
# with it; the host's own network is not touched.

FROM debian:trixie-slim AS runtime

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        iproute2 iputils-ping wireguard-tools python3 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/wireguard-netns-lab
COPY scripts/ scripts/
COPY src/ src/
COPY docker/demo-entrypoint.sh /usr/local/bin/demo-entrypoint

ENV PYTHONPATH=/opt/wireguard-netns-lab/src \
    PYTHONUNBUFFERED=1 \
    NETPROBE_DB=/var/lib/netprobe/netprobe.db
CMD ["demo-entrypoint"]

FROM runtime AS test
RUN apt-get update \
    && apt-get install -y --no-install-recommends python3-pytest \
    && rm -rf /var/lib/apt/lists/*
COPY pyproject.toml ./
COPY tests/ tests/
CMD ["python3", "-m", "pytest"]
