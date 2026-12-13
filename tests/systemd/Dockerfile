# A container that boots systemd as PID 1, with the project installed via
# "make install", to test the real units (dependencies, sandboxing, stop).
FROM debian:trixie-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        systemd systemd-sysv dbus make iproute2 iputils-ping wireguard-tools python3 \
    && rm -rf /var/lib/apt/lists/*
COPY . /src
RUN make -C /src install
CMD ["/lib/systemd/systemd"]
