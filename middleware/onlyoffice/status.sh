#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
docker compose ps
container=$(docker compose ps --quiet onlyoffice)
if [[ -z "$container" || "$(docker inspect --format '{{.State.Health.Status}}' "$container")" != healthy ]]; then
  echo "ONLYOFFICE is stopped, initializing fonts or unhealthy." >&2
  exit 1
fi
endpoint=$(docker compose port onlyoffice 80)
# Probe the published port even when Docker reports a wildcard bind address.
endpoint=${endpoint/#0.0.0.0:/127.0.0.1:}
base="http://${endpoint}"
if [[ "$(curl --noproxy '*' -fsS --max-time 10 "$base/healthcheck")" != true ]]; then
  echo "ONLYOFFICE healthcheck failed." >&2
  exit 1
fi
api="$base/web-apps/apps/api/documents/api.js"
version=$(docker compose exec -T onlyoffice dpkg-query -W -f='${Version}' onlyoffice-documentserver)
script=$(curl --noproxy '*' -fsS --max-time 15 "$api")
if [[ "$script" != *"window.DocsAPI"* || "$script" != *"_dc=$version\""* ]]; then
  echo "The editor API is missing or does not match the installed package $version." >&2
  exit 1
fi
echo "ONLYOFFICE $version healthcheck=true, editor API ready at $api"
docker compose exec -T onlyoffice /usr/local/sbin/yeying-office-fix-colorpalette.sh --check
