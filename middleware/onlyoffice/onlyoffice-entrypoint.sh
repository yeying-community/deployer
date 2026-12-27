#!/usr/bin/env bash
set -euo pipefail

/usr/local/sbin/yeying-office-fix-colorpalette.sh
exec /app/ds/run-document-server.sh
