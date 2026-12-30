#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/test-upgrade-log-path.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM

mkdir -p "$tmp_dir/bin"
cat > "$tmp_dir/bin/flock" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$tmp_dir/bin/flock"

if PATH="$tmp_dir/bin:$PATH" UPGRADE_LOG_FILE="$tmp_dir/upgrade.log" UPGRADE_LOCK_FILE="$tmp_dir/upgrade.lock" \
    bash "$script_dir/upgrade.sh" --invalid-option >"$tmp_dir/output.log" 2>&1; then
    echo 'expected invalid upgrade option to fail' >&2
    exit 1
fi

grep -q "detailed log file: $tmp_dir/upgrade.log" "$tmp_dir/output.log"
grep -q 'Usage:' "$tmp_dir/output.log"
grep -q 'Usage:' "$tmp_dir/upgrade.log"

printf '%s\n' 'upgrade entrypoint log path tests passed'
