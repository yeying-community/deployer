#!/usr/bin/env bash
# Runs inside the official container, before the vendor entrypoint or with --check.
set -euo pipefail

fail() { echo "ONLYOFFICE ColorPaletteExt: $*" >&2; exit 1; }
digest() { sha256sum "$1" | cut -d' ' -f1; }
gzip_digest() { gzip -dc "$1" | sha256sum | cut -d' ' -f1; }

original=9d92f386284e2f226e9e24455eb70b7020edac0aec5c175a8d4e92633dc0145c
patched=919cd207ca38b8512da0c4883b25c445f55736f8c7411e29b66131dbd8ad1b76
build=$(dpkg-query -W -f='${Version}' onlyoffice-documentserver)
case "$build" in
  10.0.0-169|9.4.0-129) ;;
  *) fail "unreviewed package $build" ;;
esac
case "${ONLYOFFICE_COLORPALETTE_FIX:-true}" in
  true) expected=$patched ;;
  false) expected=$original ;;
  *) fail "ONLYOFFICE_COLORPALETTE_FIX must be true or false" ;;
esac

data=/var/www/onlyoffice/Data
component=/var/www/onlyoffice/documentserver/web-apps/apps/common/main/lib/component
name=ColorPaletteExt.js
archive=$data/.private/yeying-colorpalette-fix
backup=$archive/$build
mountpoint -q "$data" || fail "persistent Data mount is missing"
[[ -f "$component/$name" ]] || fail "missing source"
current=$(digest "$component/$name")
[[ "$current" == "$original" || "$current" == "$patched" ]] || fail "unreviewed source"
compressed=missing
if [[ -e "$component/$name.gz" ]]; then
  compressed=$(gzip_digest "$component/$name.gz") || fail "invalid gzip"
  [[ "$compressed" == "$original" || "$compressed" == "$patched" ]] || fail "unreviewed gzip"
fi

verify_pair() {
  local folder=$1 sha=$2
  [[ -f "$folder/$name" && -f "$folder/$name.gz" ]] || fail "incomplete files in $folder"
  [[ "$(digest "$folder/$name")" == "$sha" ]] || fail "source checksum mismatch in $folder"
  local expanded
  expanded=$(gzip_digest "$folder/$name.gz") || fail "corrupt gzip in $folder"
  [[ "$expanded" == "$sha" ]] || fail "gzip checksum mismatch in $folder"
}

if [[ "${1:-}" == --check ]]; then
  verify_pair "$backup" "$original"
  verify_pair "$component" "$expected"
  echo "ColorPaletteExt $build: fix=${ONLYOFFICE_COLORPALETTE_FIX:-true}, source, gzip and Data backup verified."
  exit 0
fi

# Publish only a complete upstream pair. The initial image may not have a gzip yet.
if [[ ! -e "$backup" ]]; then
  [[ "$current" == "$original" ]] || fail "missing original backup, recreate from the pinned image"
  install -d -m 0700 "$archive"
  stage=$(mktemp -d "$archive/.new.XXXXXX")
  trap 'rm -rf "$stage"' EXIT
  cp "$component/$name" "$stage/$name"
  if [[ "$compressed" == "$original" ]]; then
    cp "$component/$name.gz" "$stage/$name.gz"
  else
    gzip -n -9 -c "$stage/$name" > "$stage/$name.gz"
  fi
  chmod 0400 "$stage/$name" "$stage/$name.gz"
  verify_pair "$stage" "$original"
  mv -T "$stage" "$backup"
  trap - EXIT
fi
verify_pair "$backup" "$original"

# Rebuild from the verified original on switch, freshly created container or
# interrupted two-file update. No HTTP server is running at this point.
if [[ "$current" != "$expected" || "$compressed" != "$expected" ]]; then
  stage=$(mktemp -d "$component/.yeying.XXXXXX")
  trap 'rm -rf "$stage"' EXIT
  if [[ "$expected" == "$patched" ]]; then
    sed "s|^define(\\[\\], function () {|// YeYing Project compatibility: BaseView must load before it is extended.\\ndefine(['common/main/lib/component/BaseView'], function () {|" \
      "$backup/$name" > "$stage/$name"
    gzip -n -9 -c "$stage/$name" > "$stage/$name.gz"
  else
    cp "$backup/$name" "$backup/$name.gz" "$stage/"
  fi
  verify_pair "$stage" "$expected"
  chmod 0444 "$stage/$name" "$stage/$name.gz"
  chown ds:ds "$stage/$name" "$stage/$name.gz"
  mv -f "$stage/$name" "$stage/$name.gz" "$component/"
fi
verify_pair "$component" "$expected"
echo "ColorPaletteExt $build ready (fix=${ONLYOFFICE_COLORPALETTE_FIX:-true})."
