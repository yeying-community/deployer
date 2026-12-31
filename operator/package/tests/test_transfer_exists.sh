#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/test-transfer-exists.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM

mkdir -p "$tmp_dir/bin"
cat > "$tmp_dir/bin/curl" <<'CURL'
#!/usr/bin/env bash
printf '%s' "${TRANSFER_TEST_HTTP_STATUS:-200}"
CURL
chmod +x "$tmp_dir/bin/curl"
printf '%s\n' \
    'WEBDAV_PACKAGE_AK=test-ak' \
    'WEBDAV_PACKAGE_SK=test-sk' \
    'WEBDAV_PACKAGE_BASE_URL=https://example.invalid/package' > "$tmp_dir/.env"

run_exists() {
    local expected_status=$1 http_status=$2 actual_status=0
    PATH="$tmp_dir/bin:$PATH" \
    WEBDAV_PACKAGE_ENV_FILE="$tmp_dir/.env" \
    TRANSFER_PACKAGES_LOG_FILE="$tmp_dir/transfer.log" \
    TRANSFER_PACKAGES_ROOT="$tmp_dir/packages" \
    TRANSFER_TEST_HTTP_STATUS="$http_status" \
        bash "$script_dir/transfer_packages.sh" exists artifact.tar.gz > "$tmp_dir/output.log" 2>&1 || actual_status=$?
    [[ "$actual_status" -eq "$expected_status" ]]
}

run_exists 0 200
grep -q 'remote file exists: artifact.tar.gz' "$tmp_dir/output.log"
run_exists 3 404
grep -q 'remote file is missing: artifact.tar.gz' "$tmp_dir/output.log"
run_exists 4 507
grep -q 'unable to check remote file (HTTP 507)' "$tmp_dir/output.log"

printf '%s\n' 'transfer remote existence checks passed'
