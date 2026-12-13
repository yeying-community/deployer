#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/test-webdav-listing.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM
source "$script_dir/../common/common.sh"
LOGFILE="$tmp_dir/test.log"
WEBDAV_DIR_URL="https://example.test/package"
AUTH_ARGS=(--mock-auth)
response_status=207
response_body='<D:multistatus xmlns:D="DAV:"><D:response><D:href>/package/router-service-v1.0.0-abcdef0.tar.gz</D:href></D:response></D:multistatus>'
curl_status=0
curl() {
    printf '%s\n%s' "$response_body" "$response_status"
    return "$curl_status"
}

listing=$(webdav_list_files)
[[ "$listing" == "router-service-v1.0.0-abcdef0.tar.gz" ]]

response_body+="Internal Server Error"
if webdav_list_files > "$tmp_dir/files" 2> "$tmp_dir/error"; then
    echo 'malformed XML unexpectedly succeeded' >&2
    exit 1
fi
[[ ! -s "$tmp_dir/files" ]]
grep -q 'invalid WebDAV PROPFIND XML' "$tmp_dir/error"

# Run the real upgrade list-loading block in a subshell because it exits on failure.
listing_block=$(sed -n '/^if ! remote_listing=$(webdav_list_files); then/,/^log "remote files count:/p' "$script_dir/upgrade.sh")
if (eval "$listing_block") > "$tmp_dir/upgrade" 2>&1; then
    echo 'upgrade accepted malformed XML' >&2
    exit 1
fi
grep -q 'upgrade aborted' "$tmp_dir/upgrade"

for response_body in '' '<html>error</html>'; do
    if webdav_list_files > "$tmp_dir/files" 2> "$tmp_dir/error"; then
        echo 'invalid response unexpectedly succeeded' >&2
        exit 1
    fi
done
response_body='<D:multistatus xmlns:D="DAV:"/>'
[[ -z "$(webdav_list_files)" ]]
(eval "$listing_block") > "$tmp_dir/upgrade" 2>&1
grep -q 'remote files count: 0' "$tmp_dir/upgrade"

response_status=503
if webdav_list_files > "$tmp_dir/files" 2> "$tmp_dir/error"; then
    echo 'HTTP failure unexpectedly succeeded' >&2
    exit 1
fi
curl_status=7
if webdav_list_files > "$tmp_dir/files" 2> "$tmp_dir/error"; then
    echo 'transport failure unexpectedly succeeded' >&2
    exit 1
fi
printf 'WebDAV listing regression tests passed\n'
