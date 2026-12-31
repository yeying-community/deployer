#!/usr/bin/env bash
# Publish opted-in repositories when configured Git pathspecs change on origin/main.

set -eo pipefail
umask 077

script_dir=$(cd "$(dirname "$0")" || exit 1; pwd)
source "${script_dir}/package_lock.sh"
config_file="${AUTO_PACKAGE_CONFIG_FILE:-${script_dir}/auto-package.conf}"
state_dir="${AUTO_PACKAGE_STATE_DIR:-/var/lib/deployer-auto-package}"
code_root="${AUTO_PACKAGE_CODE_ROOT:-/root/code}"
compile_script="${AUTO_PACKAGE_COMPILE_SCRIPT:-${script_dir}/compile_packages.sh}"
lock_file="${AUTO_PACKAGE_LOCK_FILE:-/tmp/operator-auto-package.lock}"
log_file="${AUTO_PACKAGE_LOG_FILE:-/opt/logs/package.log}"

mkdir -p "$(dirname "$log_file")" "$state_dir"
touch "$log_file" "$lock_file"

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$log_file"
}

log "detailed log file: ${log_file}"

initialize=0
check_only=0
initialize_repository=""

if [[ $# -gt 0 ]]; then
    case "$1" in
        --initialize)
            [[ $# -le 2 ]] || { printf 'Usage: %s [--initialize [REPOSITORY]]\n' "$0" >&2; exit 2; }
            initialize=1
            initialize_repository="${2:-}"
            ;;
        --check)
            [[ $# -eq 1 ]] || { printf 'Usage: %s [--check]\n' "$0" >&2; exit 2; }
            check_only=1
            ;;
        *) printf 'Usage: %s [--check | --initialize [REPOSITORY]]\n' "$0" >&2; exit 2 ;;
    esac
fi
if ! command -v flock >/dev/null 2>&1; then
    log "ERROR! flock is required to serialize automatic package checks"
    exit 1
fi

exec 9<>"$lock_file"
if ! flock -n 9; then
    log "automatic package check already running; skip this cycle"
    exit 0
fi

write_source_state() {
    local repository=$1 source_commit=$2 temp_file
    temp_file=$(mktemp "${state_dir}/.${repository}.source.XXXXXX") || return 1
    printf '%s\n' "$source_commit" > "$temp_file" || { rm -f "$temp_file"; return 1; }
    chmod 600 "$temp_file" || { rm -f "$temp_file"; return 1; }
    mv -f "$temp_file" "${state_dir}/${repository}.source"
}

write_pending_state() {
    local repository=$1 tag=$2 source_commit=$3 temp_file
    temp_file=$(mktemp "${state_dir}/.${repository}.pending.XXXXXX") || return 1
    printf '%s\n%s\n' "$tag" "$source_commit" > "$temp_file" || { rm -f "$temp_file"; return 1; }
    chmod 600 "$temp_file" || { rm -f "$temp_file"; return 1; }
    mv -f "$temp_file" "${state_dir}/${repository}.pending"
}

find_tag_for_range() {
    local repository_dir=$1 baseline=$2 remote_commit=$3
    shift 3
    local tag tag_body tagged_source diff_status
    FOUND_TAG=""
    FOUND_SOURCE=""

    while IFS= read -r tag; do
        [[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || continue
        tag_body=$(git -C "$repository_dir" for-each-ref --format='%(contents:body)' "refs/tags/${tag}") || continue
        tagged_source=$(printf '%s\n' "$tag_body" | sed -n 's/^Source-Commit: //p' | head -n 1)
        [[ "$tagged_source" =~ ^[0-9a-f]{40}$ ]] || continue
        git -C "$repository_dir" merge-base --is-ancestor "$baseline" "$tagged_source" || continue
        git -C "$repository_dir" merge-base --is-ancestor "$tagged_source" "$remote_commit" || continue
        if git -C "$repository_dir" diff --quiet "$baseline" "$tagged_source" -- "$@"; then
            continue
        else
            diff_status=$?
            [[ "$diff_status" -eq 1 ]] || continue
        fi
        FOUND_TAG="$tag"
        FOUND_SOURCE="$tagged_source"
        return 0
    done < <(git -C "$repository_dir" tag --list 'v[0-9]*.[0-9]*.[0-9]*' --sort=-creatordate)
    return 1
}

if [[ ! -f "$config_file" ]]; then
    log "ERROR! auto package allowlist is missing: ${config_file}"
    exit 1
fi
if [[ ! -x "$compile_script" ]]; then
    log "ERROR! compile script is missing or not executable: ${compile_script}"
    exit 1
fi
repositories=()
pathspec_repositories=()
pathspec_values=()
current_repository=""
current_repository_path_count=0
while IFS= read -r line || [[ -n "$line" ]]; do
    line=$(printf '%s' "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    [[ -n "$line" && "$line" != \#* && "$line" != \;* ]] || continue

    if [[ "$line" =~ ^\[([a-z0-9]+(-[a-z0-9]+)*)\]$ ]]; then
        if [[ -n "$current_repository" && "$current_repository_path_count" -eq 0 ]]; then
            log "ERROR! no path entries configured for repository ${current_repository}"
            exit 2
        fi
        current_repository="${BASH_REMATCH[1]}"
        for existing_repository in "${repositories[@]}"; do
            if [[ "$existing_repository" == "$current_repository" ]]; then
                log "ERROR! duplicate repository section in ${config_file}: ${current_repository}"
                exit 2
            fi
        done
        repositories+=("$current_repository")
        current_repository_path_count=0
        continue
    fi

    if [[ -z "$current_repository" || "$line" != *=* ]]; then
        log "ERROR! expected [repository] section followed by key=value entries: ${line}"
        exit 2
    fi
    key="${line%%=*}"
    value="${line#*=}"
    key=$(printf '%s' "$key" | sed 's/[[:space:]]*$//')
    value=$(printf '%s' "$value" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    if [[ "$key" != "path" ]]; then
        log "ERROR! unsupported key in ${config_file} for ${current_repository}: ${key} (supported key: path)"
        exit 2
    fi
    if [[ -z "$value" ]]; then
        log "ERROR! empty path value in ${config_file} for ${current_repository}"
        exit 2
    fi
    case "$value" in
        /*|-*|..|../*|*/..|*/../*|*' '*)
            log "ERROR! unsafe or unsupported pathspec for ${current_repository}: ${value}"
            exit 2
            ;;
    esac
    pathspec_repositories+=("$current_repository")
    pathspec_values+=("$value")
    current_repository_path_count=$((current_repository_path_count + 1))
done < "$config_file"
if [[ -n "$current_repository" && "$current_repository_path_count" -eq 0 ]]; then
    log "ERROR! no path entries configured for repository ${current_repository}"
    exit 2
fi

if [[ ${#repositories[@]} -eq 0 ]]; then
    log "ERROR! automatic package config has no repository sections: ${config_file}"
    exit 1
fi
if [[ -n "$initialize_repository" ]]; then
    configured_repository=0
    for repository in "${repositories[@]}"; do
        [[ "$repository" == "$initialize_repository" ]] && configured_repository=1
    done
    [[ "$configured_repository" -eq 1 ]] || { log "ERROR! repository is not in allowlist: ${initialize_repository}"; exit 2; }
fi

selected_repositories=()
selected_tags=()
overall_status=0
published_audit_status=0
repository_lock_fds=()
previous_repository_index=""
previous_repository_selected=0
temporary_repositories=""

release_auto_package_locks() {
    local index fd
    for index in "${!repository_lock_fds[@]}"; do
        fd="${repository_lock_fds[$index]}"
        [[ -n "$fd" ]] || continue
        close_package_repository_lock "$fd" || true
        repository_lock_fds[$index]=""
    done
    [[ -z "$temporary_repositories" ]] || rm -f "$temporary_repositories"
}
trap release_auto_package_locks EXIT

if [[ "$initialize" -eq 0 && "$check_only" -eq 0 ]]; then
    temporary_repositories=$(mktemp "${TMPDIR:-/tmp}/auto-package-audit-repositories.XXXXXX")
    printf '%s\n' "${repositories[@]}" > "$temporary_repositories"
    log "checking retained published releases for missing WebDAV artifacts"
    set +e
    COMPILE_PACKAGES_LOG_FILE="$log_file" \
        "$compile_script" --verify-published --repositories-file "$temporary_repositories" >/dev/null 2>&1
    published_audit_status=$?
    set -e
    rm -f "$temporary_repositories"
    temporary_repositories=""
    if [[ "$published_audit_status" -ne 0 ]]; then
        log "ERROR! published artifact repair check failed with exit code ${published_audit_status}; details: ${log_file}"
    fi
fi

repository_index=0
for repository in "${repositories[@]}"; do
    if [[ -n "$previous_repository_index" && "$previous_repository_selected" -eq 0 ]]; then
        previous_fd="${repository_lock_fds[$previous_repository_index]}"
        if [[ -n "$previous_fd" ]]; then
            close_package_repository_lock "$previous_fd" || true
            repository_lock_fds[$previous_repository_index]=""
        fi
    fi
    current_repository_index=$repository_index
    repository_index=$((repository_index + 1))
    previous_repository_index=$current_repository_index
    previous_repository_selected=0

    if [[ "$initialize" -eq 1 && -n "$initialize_repository" && "$repository" != "$initialize_repository" ]]; then
        continue
    fi

    repository_lock_fd=$((20 + current_repository_index))
    if open_package_repository_lock "$repository_lock_fd" "$repository"; then
        repository_lock_fds[$current_repository_index]="$repository_lock_fd"
        log "acquired repository package lock: $(package_repository_lock_file "$repository")"
    else
        lock_status=$?
        if [[ "$lock_status" -eq 1 ]]; then
            log "WARN! package task is already running for ${repository}, skip this repository; lock file: $(package_repository_lock_file "$repository")"
            repository_lock_fds[$current_repository_index]=""
            continue
        fi
        log "ERROR! unable to acquire package lock for ${repository}: $(package_repository_lock_file "$repository")"
        overall_status=1
        repository_lock_fds[$current_repository_index]=""
        continue
    fi

    repository_dir="${code_root}/${repository}"
    if [[ ! -d "$repository_dir" ]] || ! git -C "$repository_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        log "ERROR! configured repository is missing or not a Git worktree: ${repository_dir}"
        overall_status=1
        continue
    fi
    branch=$(git -C "$repository_dir" symbolic-ref --quiet --short HEAD || true)
    if [[ "$branch" != "main" ]]; then
        log "ERROR! refusing automatic package for ${repository}: expected branch main, got ${branch:-detached HEAD}"
        overall_status=1
        continue
    fi
    if [[ -n "$(git -C "$repository_dir" status --porcelain)" ]]; then
        log "ERROR! refusing automatic package for ${repository}: worktree has local changes"
        overall_status=1
        continue
    fi
    if ! git -C "$repository_dir" fetch origin main --tags >> "$log_file" 2>&1; then
        log "ERROR! failed to fetch origin/main for ${repository}"
        overall_status=1
        continue
    fi
    remote_commit=$(git -C "$repository_dir" rev-parse refs/remotes/origin/main 2>/dev/null || true)
    if [[ ! "$remote_commit" =~ ^[0-9a-f]{40}$ ]]; then
        log "ERROR! origin/main is unavailable for ${repository}"
        overall_status=1
        continue
    fi

    if [[ "$initialize" -eq 1 ]]; then
        if [[ -e "${state_dir}/${repository}.source" || -e "${state_dir}/${repository}.pending" ]]; then
            log "ERROR! automatic package state already exists for ${repository}; refusing to reset it"
            overall_status=1
            continue
        fi
        if write_source_state "$repository" "$remote_commit"; then
            log "initialized automatic package checkpoint for ${repository}: ${remote_commit}"
        else
            log "ERROR! failed to initialize automatic package checkpoint for ${repository}"
            overall_status=1
        fi
        continue
    fi

    repository_pathspecs=()
    for index in "${!pathspec_repositories[@]}"; do
        [[ "${pathspec_repositories[$index]}" == "$repository" ]] && repository_pathspecs+=("${pathspec_values[$index]}")
    done
    if [[ ${#repository_pathspecs[@]} -eq 0 ]]; then
        log "ERROR! no pathspecs configured for ${repository}"
        overall_status=1
        continue
    fi

    pending_file="${state_dir}/${repository}.pending"
    state_file="${state_dir}/${repository}.source"
    baseline=""
    if [[ -f "$pending_file" ]]; then
        pending_tag=$(sed -n '1p' "$pending_file")
        pending_source=$(sed -n '2p' "$pending_file")
        if [[ ! "$pending_tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ || ! "$pending_source" =~ ^[0-9a-f]{40}$ ]] || \
            ! git -C "$repository_dir" merge-base --is-ancestor "$pending_source" "$remote_commit"; then
            log "ERROR! invalid or unreachable pending release state for ${repository}; inspect ${pending_file}"
            overall_status=1
            continue
        fi
        checkpoint_source=$(cat "${state_dir}/${repository}.source" 2>/dev/null || true)
        if [[ "$checkpoint_source" == "$pending_source" ]]; then
            rm -f "$pending_file"
            log "cleared completed automatic release marker for ${repository}: ${pending_tag}"
            continue
        fi
        if git -C "$repository_dir" diff --quiet "$pending_source" "$remote_commit" -- "${repository_pathspecs[@]}"; then
            selected_repositories+=("$repository")
            selected_tags+=("${repository}:${pending_tag}")
            previous_repository_selected=1
            log "retrying pending automatic release for ${repository}: ${pending_tag} from ${pending_source}"
            continue
        else
            diff_status=$?
            if [[ "$diff_status" -ne 1 ]]; then
                log "ERROR! git diff failed while checking changes after pending source for ${repository}"
                overall_status=1
                continue
            fi
        fi
        if [[ "$check_only" -eq 0 ]]; then
            write_source_state "$repository" "$pending_source" || {
                log "ERROR! unable to advance checkpoint past superseded pending release for ${repository}"
                overall_status=1
                continue
            }
            rm -f "$pending_file"
        fi
        baseline="$pending_source"
        log "superseding pending automatic release for ${repository}: ${pending_tag} from ${pending_source}; configured inputs changed through ${remote_commit}"
    fi

    if [[ -z "$baseline" && ! -f "$state_file" ]]; then
        log "WARN! automatic package checkpoint is not initialized for ${repository}; run auto_package.sh --initialize ${repository}"
        continue
    fi
    [[ -n "$baseline" ]] || baseline=$(cat "$state_file")
    if [[ ! "$baseline" =~ ^[0-9a-f]{40}$ ]] || ! git -C "$repository_dir" cat-file -e "${baseline}^{commit}" 2>/dev/null; then
        log "ERROR! invalid automatic package checkpoint for ${repository}: ${state_file}"
        overall_status=1
        continue
    fi
    if ! git -C "$repository_dir" merge-base --is-ancestor "$baseline" "$remote_commit"; then
        log "ERROR! origin/main history no longer contains checkpoint ${baseline} for ${repository}; manual review required"
        overall_status=1
        continue
    fi

    if git -C "$repository_dir" diff --quiet "$baseline" "$remote_commit" -- "${repository_pathspecs[@]}"; then
        if [[ "$check_only" -eq 0 && "$baseline" != "$remote_commit" ]] && ! write_source_state "$repository" "$remote_commit"; then
            log "ERROR! unable to advance no-build checkpoint for ${repository}"
            overall_status=1
            continue
        fi
        log "no configured package inputs changed for ${repository} through ${remote_commit}"
        continue
    else
        diff_status=$?
        if [[ "$diff_status" -ne 1 ]]; then
            log "ERROR! git diff failed while checking configured inputs for ${repository}"
            overall_status=1
            continue
        fi
    fi

    if find_tag_for_range "$repository_dir" "$baseline" "$remote_commit" "${repository_pathspecs[@]}"; then
        if [[ "$check_only" -eq 0 ]]; then
            write_pending_state "$repository" "$FOUND_TAG" "$FOUND_SOURCE" || {
                log "ERROR! unable to persist recovered release tag for ${repository}"
                overall_status=1
                continue
            }
        fi
        selected_tags+=("${repository}:${FOUND_TAG}")
        log "recovered existing release tag for ${repository}: ${FOUND_TAG} from ${FOUND_SOURCE}"
    else
        selected_tags+=("")
        log "configured package inputs changed for ${repository}: ${baseline} -> ${remote_commit}"
    fi
    selected_repositories+=("$repository")
    previous_repository_selected=1
done

if [[ -n "$previous_repository_index" && "$previous_repository_selected" -eq 0 ]]; then
    previous_fd="${repository_lock_fds[$previous_repository_index]}"
    if [[ -n "$previous_fd" ]]; then
        close_package_repository_lock "$previous_fd" || true
        repository_lock_fds[$previous_repository_index]=""
    fi
fi

if [[ "$initialize" -eq 1 ]]; then
    exit "$overall_status"
fi
if [[ "$overall_status" -ne 0 ]]; then
    log "ERROR! automatic package scan had errors; no build was started"
    exit "$overall_status"
fi
if [[ ${#selected_repositories[@]} -eq 0 ]]; then
    log "no opted-in repositories need a package release"
    exit "$published_audit_status"
fi
if [[ "$check_only" -eq 1 ]]; then
    log "check-only: would publish repositories: ${selected_repositories[*]}"
    for index in "${!selected_tags[@]}"; do
        [[ -n "${selected_tags[$index]}" ]] && log "check-only: reuse pending tag ${selected_tags[$index]}"
    done
    exit 0
fi

temporary_repositories=$(mktemp "${TMPDIR:-/tmp}/auto-package-repositories.XXXXXX")
printf '%s\n' "${selected_repositories[@]}" > "$temporary_repositories"
compile_args=(--publish --repositories-file "$temporary_repositories" --success-state-dir "$state_dir")
for tag_override in "${selected_tags[@]}"; do
    [[ -n "$tag_override" ]] && compile_args+=(--tag "$tag_override")
done

log "starting automatic release for: ${selected_repositories[*]}"
set +e
held_repositories=""
for selected_repository in "${selected_repositories[@]}"; do
    if [[ -n "$held_repositories" ]]; then
        held_repositories+=','
    fi
    held_repositories+="$selected_repository"
done
COMPILE_PACKAGES_LOG_FILE="$log_file" \
    COMPILE_PACKAGES_LOCK_HELD_REPOSITORIES="$held_repositories" \
    "$compile_script" "${compile_args[@]}" >/dev/null 2>&1
compile_status=${PIPESTATUS[0]}
set -e
if [[ "$compile_status" -ne 0 ]]; then
    log "ERROR! automatic release failed with exit code ${compile_status}; successful repositories retain their own checkpoints, failed tags remain pending"
    exit "$compile_status"
fi
if [[ "$published_audit_status" -ne 0 ]]; then
    exit "$published_audit_status"
fi
log "automatic release completed for: ${selected_repositories[*]}"
