#!/usr/bin/env bash
# Invoked under upgrade.sh's existing lock, after downloading the SHA-256 sidecar.
set -euo pipefail
umask 077
[[ $# == 8 ]] || exit 2
link=$1 current=$2 archive=$3 unit=$4 wait_initial=$5 delay=$6 retries=$7 checksum=$8
root=$(dirname "$link")
name=$(basename "$archive" .tar.gz)
target="$root/$name"
[[ "$unit" =~ ^[a-zA-Z0-9][a-zA-Z0-9@_.-]*\.service$ ]]
[[ "${link##*/}" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]]
[[ "$name" =~ ^${link##*/}-service-v[0-9]+\.[0-9]+\.[0-9]+-[a-f0-9]{7}$ ]]
[[ -L "$link" && "$(readlink -f "$link")" == "$current" && "$(dirname "$current")" == "$root" ]]
[[ "$current" != "$target" && ! -e "$target" && ! -L "$target" ]]
[[ ! -e "$current/.first-install-pending" && "$checksum" =~ ^[a-f0-9]{64}$ ]]
systemctl is-active --quiet "$unit"
[[ "$(systemctl show -p WorkingDirectory --value "$unit")" == "$link" ]]
stage=$(mktemp -d "$root/.systemd-upgrade.XXXXXXXX")
stopping=0
installed=0

switch_link() {
    ln -s "${1##*/}" "$stage/next" && mv -Tf "$stage/next" "$link"
}
check_service() {
    local directory=$1 attempt
    sleep "$wait_initial"
    for ((attempt=0; attempt<=retries; attempt++)); do
        if systemctl is-active --quiet "$unit" &&
            (cd "$directory" && bash scripts/health-check.sh --level all); then
            (cd "$directory" && bash scripts/test.sh --suite smoke)
            return $?
        fi
        ((attempt == retries)) || sleep "$delay"
    done
    return 1
}
recover() {
    local active
    active=$(readlink -f "$link") || return 1
    if [[ "$active" == "$target" ]]; then
        systemctl stop "$unit" && switch_link "$current" || return 1
    elif [[ "$active" != "$current" ]]; then
        return 1
    fi
    systemctl start "$unit" && check_service "$current"
}
cleanup() {
    local rc=$?
    trap - EXIT HUP INT TERM
    if ((rc != 0 && stopping)); then
        echo "Activation failed for $unit, restoring $current" >&2
        if ! recover; then
            echo "Recovery failed for $unit, manual intervention required" >&2
            exit 21
        fi
    fi
    if ((rc != 0 && installed)) && [[ "$(readlink -f "$link")" == "$current" ]]; then
        # Never reuse a partially configured release on the next attempt.
        mv "$target" "$stage/$name"
    fi
    rm -rf -- "$stage"
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Pin the exact bytes checked, even when the shared package cache changes.
cp "$archive" "$stage/package.tar.gz"
(cd "$stage" && printf '%s  package.tar.gz\n' "$checksum" | sha256sum -c -)
tar -xzf "$stage/package.tar.gz" -C "$stage" --no-same-owner --no-same-permissions -- "$name"
[[ -d "$stage/$name" && ! -L "$stage/$name" ]]
for script in upgrade health-check test; do
    [[ -f "$stage/$name/scripts/$script.sh" && -f "$current/scripts/$script.sh" ]]
done
mv -T "$stage/$name" "$target"
installed=1
hook() { (cd "$target" && bash scripts/upgrade.sh "$1" "$current" "$target"); }
hook prepare
hook copy-config
hook post-copy
[[ "$(readlink -f "$link")" == "$current" ]]
stopping=1
systemctl stop "$unit"
switch_link "$target"
systemctl start "$unit"
check_service "$target"
hook finalize
[[ "$(readlink -f "$link")" == "$target" ]]
echo "Activated $unit -> $name"
