#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
# Leave the container and its volumes intact for restart and recovery.
docker compose stop onlyoffice
