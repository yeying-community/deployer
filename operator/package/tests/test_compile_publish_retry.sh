#!/usr/bin/env bash
# Exercise the normal CLI with real tags, worktrees and multi-artifact manifests.
set -euo pipefail
script_dir=$(cd "$(dirname "$0")/.." && pwd)
tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/test-publish-retry.XXXXXX")
trap 'rm -rf "$tmp_dir"' EXIT
export RETRY_TEST_ROOT="$tmp_dir"
mkdir -p "$tmp_dir/operator/package" "$tmp_dir/operator/common" "$tmp_dir/bin" "$tmp_dir/packages" "$tmp_dir/remote" "$tmp_dir/code"
cp "$script_dir/compile_packages.sh" "$script_dir/package_manifest.sh" "$script_dir/package_lock.sh" "$tmp_dir/operator/package/"
cp "$script_dir/../common/common.sh" "$tmp_dir/operator/common/"
python3 - "$tmp_dir" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
p = root / 'operator/package/compile_packages.sh'
s = p.read_text().replace('code_root="/root/code"', f'code_root="{root}/code"')
s = s.replace('package_root="/opt/package"', f'package_root="{root}/packages"')
s = s.replace('load_host_profile /etc/profile', ': # host profile disabled for isolated fixture')
# macOS Bash 3.2 treats empty arrays as unset under nounset. Production uses Bash 5.
s = s.replace('load_host_profile /etc/profile', ':').replace('set -euo pipefail', 'set -eo pipefail')
p.write_text(s)
PY
printf 'sample\n' > "$tmp_dir/operator/package/manual-package.conf"
printf 'FILE_VERIFY=sha256sum\nWEBDAV_PACKAGE_BASE_URL=https://example.invalid/package\n' > "$tmp_dir/operator/package/.env"
for tool in sleep flock; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp_dir/bin/$tool"
    chmod +x "$tmp_dir/bin/$tool"
done
cat > "$tmp_dir/operator/package/transfer_packages.sh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
root=$RETRY_TEST_ROOT
filename=$2
if [[ "$1" == exists ]]; then
    [[ -f "$root/remote/$filename" ]] && exit 0
    exit 3
fi
[[ "$1" == upload ]] || exit 2
printf '%s\n' "$filename" >> "$root/transfers"
# Every file and the manifest must already be retained before the first upload.
manifest=$(find "$root/packages" -name 'release-manifest-*.json' | head -n 1)
[[ -f "$manifest" ]]
if [[ -f "$root/fail" && "$filename" == *"$(cat "$root/fail")"* ]]; then
    printf 'ERROR! upload failed for %s, http status 507\n' "$filename" >&2
    exit 4
fi
if [[ -f "$root/remote/$filename" ]]; then
    cmp -s "$root/packages/$filename" "$root/remote/$filename"
else
    cp "$root/packages/$filename" "$root/remote/$filename"
fi
STUB

git init --bare --initial-branch=main "$tmp_dir/origin.git" >/dev/null
git clone "$tmp_dir/origin.git" "$tmp_dir/code/sample" >/dev/null 2>&1
repo="$tmp_dir/code/sample"
git -C "$repo" config user.name 'Publish Retry Test'
git -C "$repo" config user.email 'retry@example.invalid'
mkdir -p "$repo/scripts"
cat > "$repo/scripts/tag.sh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
source_commit=$(git rev-parse origin/main)
count=$(git tag --list | wc -l | tr -d ' ')
tag="v1.0.$((count + 1))"
git tag -a "$tag" -m "Release $tag" -m "Source-Commit: $source_commit" "$source_commit"
git --git-dir="$RETRY_TEST_ROOT/origin.git" fetch "$PWD" "refs/tags/$tag:refs/tags/$tag" >/dev/null 2>&1
printf 'TAG=%s SOURCE_COMMIT=%s\n' "$tag" "$source_commit"
STUB
cat > "$repo/scripts/package-api.json" <<'JSON'
{"api_version":1,"supports":["--ref","--source-commit","--version","--output-dir"],"creates_git_tags":false,"pushes_git_refs":false,"builds_in_isolated_checkout":true,"manifest":"release-manifest.json"}
JSON
cat > "$repo/scripts/package.sh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
while [[ $# -gt 0 ]]; do
    case "$1" in
        --ref) shift 2 ;;
        --source-commit) commit=$2; shift 2 ;;
        --version) version=$2; shift 2 ;;
        --output-dir) output=$2; shift 2 ;;
        *) exit 2 ;;
    esac
done
printf 'build\n' >> "$RETRY_TEST_ROOT/builds"
jq -n --arg commit "$commit" '{schema_version:1,repository:"sample",source_commit:$commit,artifacts:[]}' > "$output/release-manifest.json"
for site in first second; do
    unit="sample-$site-web"
    unit_version=$version
    [[ "$site" != second ]] || unit_version=2.0.0
    name="$unit-v$unit_version-${commit:0:7}"
    mkdir -p "$output/staging/$name"
    printf '<html>%s</html>\n' "$site" > "$output/staging/$name/index.html"
    tar -czf "$output/$name.tar.gz" -C "$output/staging" "$name"
    sha=$(sha256sum "$output/$name.tar.gz" | awk '{print $1}')
    jq --arg unit "$unit" --arg version "$unit_version" --arg root "$name" --arg sha "$sha" --arg site "$site" \
        '.artifacts += [{unit_id:$unit,type:"static",version:$version,package:($root+".tar.gz"),package_root:$root,sha256:$sha,static_targets:[{site_id:$site,path:("/opt/deploy/static/"+$site),health_check_path:"/index.html"}]}]' \
        "$output/release-manifest.json" > "$output/next.json"
    mv "$output/next.json" "$output/release-manifest.json"
done
STUB
git -C "$repo" add .
git -C "$repo" commit -m initial >/dev/null
git --git-dir="$tmp_dir/origin.git" fetch "$repo" main:refs/heads/main >/dev/null 2>&1
run_compile() {
    PATH="$tmp_dir/bin:$PATH" COMPILE_PACKAGES_LOG_FILE="$tmp_dir/package.log" \
    COMPILE_PACKAGES_LOCK_FILE="$tmp_dir/package.lock" \
        bash "$tmp_dir/operator/package/compile_packages.sh" --publish "$@" > "$tmp_dir/run.log" 2>&1 || {
            cat "$tmp_dir/run.log"
            return 1
        }
}
run_verify_published() {
    PATH="$tmp_dir/bin:$PATH" COMPILE_PACKAGES_LOG_FILE="$tmp_dir/package.log" \
    COMPILE_PACKAGES_LOCK_FILE="$tmp_dir/package.lock" \
        bash "$tmp_dir/operator/package/compile_packages.sh" --verify-published --repositories-file "$tmp_dir/operator/package/manual-package.conf" > "$tmp_dir/verify.log" 2>&1 || {
            cat "$tmp_dir/verify.log"
            return 1
        }
}
expect_failure() {
    if run_compile "$@"; then echo 'expected publish failure' >&2; exit 1; fi
}
assert_count() {
    [[ "$(wc -l < "$tmp_dir/$1" | tr -d ' ')" == "$2" ]]
}

# Partial artifact failure must retain all files, omit remote manifest and fail.
printf 'second-web\n' > "$tmp_dir/fail"
expect_failure
grep -q "detailed log file: $tmp_dir/package.log" "$tmp_dir/run.log"
grep -q 'HTTP 507 Insufficient Storage' "$tmp_dir/package.log"
grep -q 'HTTP 507 Insufficient Storage' "$tmp_dir/run.log"
if grep -q 'retrying .* after .* backoff' "$tmp_dir/run.log"; then
    echo 'HTTP 507 unexpectedly triggered an upload retry' >&2
    exit 1
fi
assert_count builds 1
[[ "$(git -C "$repo" tag --list | wc -l | tr -d ' ')" == 1 ]]
manifest=$(find "$tmp_dir/packages" -name 'release-manifest-*.json')
[[ -f "$manifest" && ! -e "$manifest.published" ]]
[[ ! -e "$tmp_dir/remote/${manifest##*/}" ]]
first_package=$(jq -r '.artifacts[0].package' "$manifest")
first_hash=$(sha256sum "$tmp_dir/packages/$first_package")
rm "$tmp_dir/fail"
run_compile
assert_count builds 1
[[ -f "$manifest.published" && -f "$tmp_dir/remote/${manifest##*/}" ]]
[[ "$first_hash" == "$(sha256sum "$tmp_dir/packages/$first_package")" ]]
transfers=$(wc -l < "$tmp_dir/transfers" | tr -d ' ')
run_compile
assert_count transfers "$transfers"
assert_count builds 1

# A later remote cleanup must be repaired from the retained, validated release.
first_sidecar="${first_package}.sha256sum"
rm "$tmp_dir/remote/$first_package" "$tmp_dir/remote/$first_sidecar"
run_verify_published
[[ -f "$tmp_dir/remote/$first_package" && -f "$tmp_dir/remote/$first_sidecar" ]]
grep -q 'restoring from retained local artifacts: sample v1.0.1' "$tmp_dir/package.log"
assert_count builds 1
[[ "$(git -C "$repo" tag --list | wc -l | tr -d ' ')" == 1 ]]

# Explicit/automatic pending tags reuse the retained files and advance state only after publication.
rm "$manifest.published" "$tmp_dir/remote/${manifest##*/}"
printf 'release-manifest\n' > "$tmp_dir/fail"
expect_failure --tag sample:v1.0.1 --success-state-dir "$tmp_dir/state"
[[ ! -f "$tmp_dir/state/sample.source" ]]
assert_count builds 1
rm "$tmp_dir/fail"
run_compile --tag sample:v1.0.1 --success-state-dir "$tmp_dir/state"
[[ "$(cat "$tmp_dir/state/sample.source")" == "$(git -C "$repo" rev-parse HEAD)" ]]
[[ ! -e "$tmp_dir/state/sample.pending" ]]
assert_count builds 1

# A legacy partial failure may have left packages but lost the temp manifest.
legacy_manifest="$manifest"
legacy_package="$first_package"
rm -f "$legacy_manifest" "$legacy_manifest.published"
legacy_hash=$(sha256sum "$tmp_dir/packages/$legacy_package")
run_compile
[[ -f "$legacy_manifest" ]]
[[ "$legacy_hash" == "$(sha256sum "$tmp_dir/packages/$legacy_package")" ]]
assert_count builds 2

# The manifest itself can fail after every artifact uploaded.
printf 'next\n' > "$repo/next.txt"
git -C "$repo" add next.txt
git -C "$repo" commit -m next >/dev/null
git --git-dir="$tmp_dir/origin.git" fetch "$repo" main:refs/heads/main >/dev/null 2>&1
printf 'release-manifest\n' > "$tmp_dir/fail"
expect_failure
assert_count builds 3
pending_manifest=$(find "$tmp_dir/packages" -name '*-v1.0.2-*.json')
[[ -f "$pending_manifest" && ! -e "$pending_manifest.published" ]]

# A newer main must finish the retained release before attempting another build.
printf 'newer\n' >> "$repo/next.txt"
git -C "$repo" commit -am newer >/dev/null
git --git-dir="$tmp_dir/origin.git" fetch "$repo" main:refs/heads/main >/dev/null 2>&1
expect_failure
assert_count builds 3
rm "$tmp_dir/fail"
run_compile
[[ -f "$pending_manifest.published" ]]
assert_count builds 4

# Changing destination invalidates the completion record.
printf 'WEBDAV_PACKAGE_BASE_URL=https://example.invalid/another\n' >> "$tmp_dir/operator/package/.env"
run_compile
assert_count builds 4
[[ "$(wc -l < "$tmp_dir/transfers" | tr -d ' ')" -gt "$transfers" ]]

# Corrupt retained bytes must prevent retries and completion state.
latest_manifest=$(find "$tmp_dir/packages" -name '*-v1.0.3-*.json')
latest_package=$(jq -r '.artifacts[0].package' "$latest_manifest")
rm "$latest_manifest.published"
printf 'corrupt' >> "$tmp_dir/packages/$latest_package"
expect_failure
[[ ! -e "$latest_manifest.published" ]]
assert_count builds 4
printf 'compile publish retry integration tests passed\n'
