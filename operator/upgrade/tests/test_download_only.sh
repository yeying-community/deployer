#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
upgrade_sh="$script_dir/upgrade.sh"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/test-download-only.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT HUP INT TERM

# shellcheck disable=SC1091
source "$script_dir/../common/common.sh"
LOGFILE="$tmp_dir/test.log"
: > "$LOGFILE"

# macOS ships bash 3.2 without mapfile; production uses bash 4+.
if ! command -v mapfile >/dev/null 2>&1; then
    mapfile() {
        local var=$2 line
        local -a values=()
        while IFS= read -r line; do
            values+=("$line")
        done
        eval "$var=(\"\${values[@]}\")"
    }
fi

package_root="$tmp_dir/package"
deploy_root="$tmp_dir/deploy"
mkdir -p "$package_root"

transfer_log="$tmp_dir/transfer.log"
: > "$transfer_log"
transfer_script="$tmp_dir/transfer.sh"
cat > "$transfer_script" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$2" >> "$TRANSFER_LOG"
: > "$PACKAGE_ROOT_TEST/$2"
EOF
chmod +x "$transfer_script"
export TRANSFER_LOG="$transfer_log"
export PACKAGE_ROOT_TEST="$package_root"

verify_algorithm_enabled() {
    return 1
}

verify_downloaded_package() {
    return 0
}

eval "$(sed -n '/^download_latest_service_packages() {/,/^}/p' "$upgrade_sh")"

MODULES=(router)
remote_files=(
    router-service-v0.0.1-aaaaaaa.tar.gz
    router-service-v0.0.2-bbbbbbb.tar.gz
    unrelated-service-v9.9.9-ccccccc.tar.gz
)
overall_status=0

download_latest_service_packages

[[ "$overall_status" -eq 0 ]]
downloads=()
while IFS= read -r downloaded_name; do
    downloads+=("$downloaded_name")
done < "$transfer_log"
[[ ${#downloads[@]} -eq 1 ]]
[[ "${downloads[0]}" == "router-service-v0.0.2-bbbbbbb.tar.gz" ]]
[[ -f "$package_root/router-service-v0.0.2-bbbbbbb.tar.gz" ]]
[[ ! -d "$deploy_root" ]]

: > "$transfer_log"
remote_files=(unrelated-service-v9.9.9-ccccccc.tar.gz)
overall_status=0
download_latest_service_packages
[[ "$overall_status" -eq 1 ]]
[[ ! -s "$transfer_log" ]]

# Static artifacts: download-only must validate and keep files, but must not
# require the deployment handler or touch the deployment directory.
script_dir="$tmp_dir/operator/upgrade"
mkdir -p "$script_dir" "$tmp_dir/operator/package"
cat > "$tmp_dir/operator/package/package_manifest.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$tmp_dir/operator/package/package_manifest.sh"

static_units_config="$tmp_dir/static-units.conf"
printf 'homepage homepage-web homepage-yeying https://example.com\n' > "$static_units_config"

manifest_name="release-manifest-homepage-v0.0.1-abcdef1.json"
package_name="homepage-web-v0.0.1-abcdef1.tar.gz"
cat > "$package_root/$manifest_name" <<'EOF'
{
  "schema_version": 1,
  "repository": "homepage",
  "source_commit": "abcdef1000000000000000000000000000000000",
  "artifacts": [
    {
      "unit_id": "homepage-web",
      "type": "static",
      "version": "0.0.1",
      "package": "homepage-web-v0.0.1-abcdef1.tar.gz",
      "package_root": "homepage-web-v0.0.1-abcdef1",
      "static_targets": [
        {
          "site_id": "homepage-yeying",
          "path": "/opt/deploy/static/homepage-yeying",
          "health_check_path": "/"
        }
      ]
    }
  ]
}
EOF
: > "$package_root/$package_name"

eval "$(sed -n '/^upgrade_static_units() {/,/^}/p' "$upgrade_sh")"

remote_files=("$manifest_name" "$package_name")
overall_status=0
upgrade_static_units download-only

[[ "$overall_status" -eq 0 ]]
[[ -f "$package_root/$manifest_name" ]]
[[ -f "$package_root/$package_name" ]]
[[ ! -e "$deploy_root/static/homepage-yeying" ]]
grep -q "static artifacts downloaded for homepage-yeying" "$LOGFILE"

printf '%s\n' 'download-only tests passed'
