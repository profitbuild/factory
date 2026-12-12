#!/usr/bin/env bash
# ============================================================
# What the spring-boot profile needs of the machine before a run starts (backlog #0-345): plugins/autopilot/scripts/preflight.sh
# adds each line this prints to its reasons, so an empty output is a pass. Docker: the Testcontainers tests need it,
# and without it the gate would stop on the first module (moved from preflight.sh with the rest of what is the stack's).
# ============================================================
set -uo pipefail
docker info >/dev/null 2>&1 || echo "Docker is not reachable (Testcontainers tests need it)"
exit 0
