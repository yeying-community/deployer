#!/usr/bin/env bash
# Run on Linux with GNU tar/coreutils. No real systemctl, network, or services.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
eval "$(sed -n '/^systemd_unit_for_module() {/,/^}/p' "$here/upgrade.sh")"
UPGRADE_SYSTEMD_UNITS="app=app.service app-hub=machine-hub.service"
[[ "$(systemd_unit_for_module app)" == app.service ]]
[[ "$(systemd_unit_for_module app-hub)" == machine-hub.service ]]
[[ -z "$(systemd_unit_for_module other)" ]]
for invalid in 'app=bad' 'app=../app.service' 'app=app.service app=other.service' 'app=x.service other=x.service'; do
    if UPGRADE_SYSTEMD_UNITS="$invalid" systemd_unit_for_module app >/dev/null; then exit 1; fi
done
if [[ "$(uname)" != Linux ]]; then echo 'mapping passed, activation requires Linux'; exit 0; fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp/bin:$PATH"
export TEST_LINK="$tmp/deploy/app" TEST_LOG="$tmp/events"
old=app-service-v0.0.1-1111111
new=app-service-v0.0.2-2222222
mkdir -p "$tmp/bin" "$tmp/deploy" "$tmp/$new/scripts"
cat > "$tmp/bin/systemctl" <<'SH'
#!/usr/bin/env bash
set -eu
[[ "${!#}" == app.service ]]
case "$1" in
  is-active) exit 0 ;;
  show) echo "$TEST_LINK" ;;
  start|stop)
    echo "$1 $(readlink "$TEST_LINK")" >> "$TEST_LOG"
    [[ "${FAIL:-}" != "$1" || "$(<"$TEST_LINK/version")" == old ]] ;;
  *) exit 2 ;;
esac
SH
chmod +x "$tmp/bin/systemctl"
cat > "$tmp/$new/scripts/upgrade.sh" <<'SH'
set -e
[[ "${FAIL:-}" != "$1" ]]
if [[ "$1" == copy-config ]]; then cp "$2/.env" "$3/.env"; fi
SH
cat > "$tmp/$new/scripts/health-check.sh" <<'SH'
[[ "$*" == '--level all' && -f .env && ( "${FAIL:-}" != health || "$(<version)" == old ) ]]
SH
cat > "$tmp/$new/scripts/test.sh" <<'SH'
[[ "$*" == '--suite smoke' && ( "${FAIL:-}" != smoke || "$(<version)" == old ) ]]
SH
cp -R "$tmp/$new" "$tmp/deploy/$old"
echo settings > "$tmp/deploy/$old/.env"
echo old > "$tmp/deploy/$old/version"
echo new > "$tmp/$new/version"
ln -s "$old" "$TEST_LINK"
tar -czf "$tmp/$new.tar.gz" -C "$tmp" "$new"
digest=$(sha256sum "$tmp/$new.tar.gz" | cut -d' ' -f1)
activate() {
    bash "$here/upgrade_systemd_service.sh" "$TEST_LINK" "$tmp/deploy/$old" "$tmp/$new.tar.gz" app.service 0 0 0 "$1"
}
for FAIL in digest prepare copy-config post-copy start health smoke finalize; do
    export FAIL
    : > "$TEST_LOG"
    checksum=$digest
    if [[ "$FAIL" == digest ]]; then checksum=$(printf '%064d' 0); fi
    if activate "$checksum" >"$tmp/result" 2>&1; then echo "accepted failed $FAIL"; exit 1; fi
    [[ "$(readlink "$TEST_LINK")" == "$old" && ! -e "$tmp/deploy/$new" ]]
    case "$FAIL" in
      digest|prepare|copy-config|post-copy) [[ ! -s "$TEST_LOG" ]] ;;
      *) [[ "$(tail -1 "$TEST_LOG")" == "start $old" ]] ;;
    esac
done
unset FAIL
: > "$TEST_LOG"
activate "$digest"
[[ "$(readlink "$TEST_LINK")" == "$new" ]]
cmp "$TEST_LINK/.env" "$tmp/deploy/$old/.env"
[[ "$(cat "$TEST_LOG")" == "$(printf 'stop %s\nstart %s' "$old" "$new")" ]]
echo "systemd preparation, activation and rollback tests passed"
