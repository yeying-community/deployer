#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/test-package-lock.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT

source "$script_dir/package_lock.sh"
PACKAGE_REPOSITORY_LOCK_DIR="$tmp_dir/locks"

cat > "$tmp_dir/flock" <<'STUB'
#!/usr/bin/env bash
[[ "${PACKAGE_LOCK_REPOSITORY:-}" != "${PACKAGE_LOCK_BUSY_REPOSITORY:-}" ]]
STUB
chmod +x "$tmp_dir/flock"
export PATH="$tmp_dir:$PATH"
export PACKAGE_LOCK_BUSY_REPOSITORY=router

if open_package_repository_lock 50 router; then
    echo 'busy repository lock unexpectedly acquired' >&2
    exit 1
else
    [[ "$?" -eq 1 ]]
fi

PACKAGE_LOCK_BUSY_REPOSITORY=homepage open_package_repository_lock 51 router
[[ -f "$tmp_dir/locks/router.lock" ]]
grep -q "pid=$$" "$tmp_dir/locks/router.lock"
close_package_repository_lock 51

echo 'repository package lock tests passed'
