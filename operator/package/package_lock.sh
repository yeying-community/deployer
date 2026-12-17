#!/usr/bin/env bash
# Shared repository-level lock helpers for manual and automatic packaging.

PACKAGE_REPOSITORY_LOCK_DIR="${PACKAGE_REPOSITORY_LOCK_DIR:-/tmp/operator-package-locks}"

package_repository_lock_file() {
    local repository=$1
    [[ "$repository" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || return 2
    printf '%s/%s.lock\n' "$PACKAGE_REPOSITORY_LOCK_DIR" "$repository"
}

open_package_repository_lock() {
    local fd=$1 repository=$2 lock_file escaped_lock_file holder
    [[ "$fd" =~ ^[0-9]+$ ]] || return 2
    lock_file=$(package_repository_lock_file "$repository") || return 2
    mkdir -p "$PACKAGE_REPOSITORY_LOCK_DIR" || return 2
    touch "$lock_file" || return 2

    printf -v escaped_lock_file '%q' "$lock_file"
    eval "exec ${fd}<>${escaped_lock_file}"
    if ! PACKAGE_LOCK_REPOSITORY="$repository" flock -n "$fd"; then
        close_package_repository_lock "$fd"
        return 1
    fi

    holder="pid=$$ user=$(id -un 2>/dev/null || printf unknown) started=$(date '+%Y-%m-%d %H:%M:%S') cwd=$PWD"
    printf '%s\n' "$holder" > "$lock_file"
}

close_package_repository_lock() {
    local fd=$1
    [[ "$fd" =~ ^[0-9]+$ ]] || return 2
    eval "exec ${fd}>&-"
}
