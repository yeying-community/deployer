#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --force-recreate ) ]]; then
  echo "Usage: ./start.sh [--force-recreate]" >&2
  exit 1
fi
if [[ ! -f .env ]]; then
  echo "Copy .env.template to .env and configure the Office JWT secret first." >&2
  exit 1
fi

# Read the resolved settings (including shell overrides) without sourcing .env
# as shell code or printing credentials. Protect the former 8.2 deployment.
docker compose config --format json | python3 -c '
import hashlib, json, sys
config = json.load(sys.stdin)
service = config["services"]["onlyoffice"]
secret = service["environment"]["JWT_SECRET"]
reviewed = {
    "onlyoffice/documentserver:10.0.0.1@sha256:ca17889f10b11141cc6441836aebdd2835cf3e1b49681b2fd6e155c94b7850b3",
    "onlyoffice/documentserver:9.4.0@sha256:e3da62a847b9a5d51a11f73cfea1d9c13c3be3809614490d4edddcf01dcf919b",
}
if config["name"] == "onlyoffice" or service["image"] not in reviewed:
    sys.exit("Use a new ONLYOFFICE_INSTANCE and a reviewed, pinned image. See README.md before upgrading.")
if service["environment"]["ONLYOFFICE_COLORPALETTE_FIX"] not in {"true", "false"}:
    sys.exit("ONLYOFFICE_COLORPALETTE_FIX must be true or false.")
# The previous public .env.template contained a real-looking example.
if len(secret.strip().encode()) < 32 or hashlib.sha256(secret.encode()).hexdigest() == "7e2f469f4b49867b9ce7627dc2940ad2bdc890807a152b118119c872704dc770":
    sys.exit("Replace ONLYOFFICE_JWT_SECRET with a new random secret and configure Project to match.")
'
docker compose up -d --wait --wait-timeout 420 "$@"
./status.sh
