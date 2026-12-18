#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/test-first-install.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM

LOGFILE="$tmp_dir/test.log"
: > "$LOGFILE"
log() { printf '%s\n' "$*" >> "$LOGFILE"; }

eval "$(sed -n '/^confirm_first_install() {/,/^}/p' "$script_dir/upgrade.sh")"

# A timer or other non-interactive caller must never receive an implicit
# approval to unpack and start a service for the first time.
if confirm_first_install knowledge 0.0.4; then
    echo 'expected non-interactive first deployment to require confirmation' >&2
    exit 1
fi

grep -q 'requires an interactive terminal' "$LOGFILE"
grep -q 'scripts/starter.sh start' "$script_dir/upgrade.sh"
grep -q '\.first-install-pending' "$script_dir/upgrade.sh"
grep -q 'retrying previously confirmed first deployment' "$script_dir/upgrade.sh"

printf '%s\n' 'first-install guard tests passed'
