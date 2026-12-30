#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/test-transfer-log-path.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM

if TRANSFER_PACKAGES_LOG_FILE="$tmp_dir/transfer.log" \
    bash "$script_dir/transfer_packages.sh" upload nested/file.tar.gz >"$tmp_dir/output.log" 2>&1; then
    echo 'expected transfer filename validation to fail' >&2
    exit 1
fi

grep -q "detailed log file: $tmp_dir/transfer.log" "$tmp_dir/output.log"
grep -q 'filename only, path is not allowed' "$tmp_dir/output.log"
grep -q 'filename only, path is not allowed' "$tmp_dir/transfer.log"

printf '%s\n' 'transfer entrypoint log path tests passed'
