# wireguard-netns-lab — run `make` to list the targets.
#
# Everything runs inside Docker, except `install`/`uninstall`, which you run
# yourself with sudo. The lab container needs --privileged to create network
# namespaces; they live inside the container and vanish with it.

SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

DESTDIR ?=
PREFIX  ?= /opt/wireguard-netns-lab
CONFDIR ?= /etc/wireguard-netns-lab
UNITDIR ?= /etc/systemd/system

SHELLCHECK_IMAGE := koalaman/shellcheck:v0.11.0
RUFF_IMAGE       := ghcr.io/astral-sh/ruff:0.17.7
GITLEAKS_IMAGE   := zricethezav/gitleaks:v8.30.1
ACTIONLINT_IMAGE := rhysd/actionlint:1.7.12
IMAGE            := wireguard-netns-lab
DEMO             := wireguard-netns-lab-demo
LAB_RUN          := docker run --rm --privileged --network none

# "=" (not ":=") defers running git until a target actually needs the list.
SHELL_FILES = $(shell git ls-files '*.sh')

.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

## --- Quality -------------------------------------------------------------

.PHONY: lint
lint: ## shellcheck, ruff (lint + format check) and actionlint
	docker run --rm -v "$(CURDIR):/mnt:ro" -w /mnt $(SHELLCHECK_IMAGE) $(SHELL_FILES)
	docker run --rm -v "$(CURDIR):/io:ro" -w /io $(RUFF_IMAGE) check --no-cache .
	docker run --rm -v "$(CURDIR):/io:ro" -w /io $(RUFF_IMAGE) format --no-cache --check .
	docker run --rm -v "$(CURDIR):/repo:ro" -w /repo $(ACTIONLINT_IMAGE) -no-color

.PHONY: format
format: ## Auto-format Python code with ruff
	docker run --rm -v "$(CURDIR):/io" -w /io --user "$$(id -u):$$(id -g)" $(RUFF_IMAGE) format --no-cache .

.PHONY: secrets
secrets: ## Scan every commit in git history for leaked secrets (gitleaks)
	docker run --rm -v "$(CURDIR):/repo:ro" $(GITLEAKS_IMAGE) git /repo --redact --no-banner

.PHONY: image
image:
	docker build -q --target test -t $(IMAGE):test . >/dev/null
	docker build -q --target runtime -t $(IMAGE):latest . >/dev/null

.PHONY: test
test: image ## Unit tests (pytest), no privileges needed
	docker run --rm $(IMAGE):test python3 -m pytest

.PHONY: test-integration
test-integration: image ## Real namespaces + WireGuard + fault injection
	$(LAB_RUN) $(IMAGE):test tests/integration/lab_test.sh

.PHONY: test-systemd
test-systemd: ## Boot systemd in a container and run the real units
	tests/systemd/run.sh

.PHONY: verify-units
verify-units: ## systemd-analyze verify + security score of the units
	tests/verify_units.sh

.PHONY: check
check: lint secrets test test-integration verify-units test-systemd ## Everything CI runs

## --- Demo ----------------------------------------------------------------

.PHONY: demo
demo: image ## Start the lab and netprobe in the background
	docker rm -f $(DEMO) >/dev/null 2>&1 || true
	docker run -d --name $(DEMO) --privileged --network none $(IMAGE):latest >/dev/null
	@echo "Started. Try: make logs | make status | make chaos-loss | make chaos-clear | make down"

.PHONY: logs
logs: ## Follow netprobe output
	docker logs -f $(DEMO)

.PHONY: status
status: ## Show addresses, tunnel and a ping
	docker exec $(DEMO) scripts/lab.sh status

.PHONY: chaos-latency
chaos-latency: ## Add 200 ms of delay to the cable
	docker exec $(DEMO) scripts/lab.sh chaos latency 200

.PHONY: chaos-loss
chaos-loss: ## Drop 30% of packets on the cable
	docker exec $(DEMO) scripts/lab.sh chaos loss 30

.PHONY: chaos-down
chaos-down: ## Take the tunnel interface down
	docker exec $(DEMO) scripts/lab.sh chaos down

.PHONY: chaos-clear
chaos-clear: ## Remove every injected fault
	docker exec $(DEMO) scripts/lab.sh chaos clear

.PHONY: down
down: ## Stop the demo (tears the lab down cleanly)
	docker stop $(DEMO) >/dev/null && docker rm $(DEMO) >/dev/null

## --- Real host (run with sudo) ---------------------------------------------

.PHONY: install
install: ## Install scripts, netprobe, config template and systemd units
	install -d -m 755 $(DESTDIR)$(PREFIX)/scripts $(DESTDIR)$(PREFIX)/src/netprobe
	install -m 755 scripts/lab.sh $(DESTDIR)$(PREFIX)/scripts/
	install -m 644 src/netprobe/*.py $(DESTDIR)$(PREFIX)/src/netprobe/
	install -d -m 755 $(DESTDIR)$(UNITDIR)
	install -m 644 systemd/wg-lab.service systemd/netprobe.service $(DESTDIR)$(UNITDIR)/
	install -d -m 755 $(DESTDIR)$(CONFDIR)
	@if [ ! -e $(DESTDIR)$(CONFDIR)/lab.env ]; then \
		install -m 644 .env.example $(DESTDIR)$(CONFDIR)/lab.env; \
	fi
	@echo "Next: sudo systemctl daemon-reload && sudo systemctl enable --now netprobe.service"

.PHONY: uninstall
uninstall: ## Stop and remove the units and files (keeps config and data)
	-systemctl disable --now netprobe.service wg-lab.service
	rm -f $(DESTDIR)$(UNITDIR)/wg-lab.service $(DESTDIR)$(UNITDIR)/netprobe.service
	rm -rf $(DESTDIR)$(PREFIX)
	@echo "Kept $(CONFDIR) and /var/lib/netprobe. Run 'sudo systemctl daemon-reload'."
