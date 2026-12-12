#!/usr/bin/env bash
#
# 生成随机密码，结果直接输出到标准输出，不带任何说明文字，
# 方便用 $(...) 捕获，或者直接粘贴到 .env / docker-compose / 配置文件里。
#
# 用法:
#   generate_password.sh [选项] [长度]
#
# 长度表示「密码字符数」，默认为 32。
#
# 字符集说明:
#   --safe   (默认) 字母、数字以及 . _ - ，适合绝大多数 .env / compose / shell 场景
#   --symbol 在 --safe 基础上增加 ! @ # % ^ & * + = 等符号，
#            强度更高，但可能需要转义后才能放进 shell 或 YAML
#
# 示例:
#   PASSWORD=$(./scripts/generate_password.sh 24)
#   SECRET=$(./scripts/generate_password.sh --symbol 32)
#   API_KEY=$(./scripts/generate_password.sh --safe 40)

set -euo pipefail

readonly DEFAULT_LENGTH=32
readonly MAX_LENGTH=4096

# 字符集里的 '-' 一律放在末尾，避免被 tr 解析成区间运算符。
readonly CHARSET_SAFE='A-Za-z0-9_.-'
readonly CHARSET_SYMBOL='A-Za-z0-9_.!@#%^&*+=-'

usage() {
    cat <<'EOF'
用法: generate_password.sh [选项] [长度]

生成随机密码并输出到标准输出（只输出密码本身，不带说明文字）。

选项:
  -s, --safe     使用安全字符集：字母、数字、. _ -（默认）
  -y, --symbol   使用带符号字符集：在安全字符集上增加 ! @ # % ^ & * + =
  -h, --help     显示本帮助并退出

长度:
  默认为 32，表示密码字符数。

示例:
  PASSWORD=$(./scripts/generate_password.sh 24)
  SECRET=$(./scripts/generate_password.sh --symbol 32)
EOF
}

die() {
    printf '错误: %s\n' "$*" >&2
    exit 1
}

# 生成指定长度的随机字符串。
gen_password() {
    local charset="$1" count="$2" out

    # 用进程替换代替管道，避免 head 提前退出导致 tr 收到 SIGPIPE。
    out="$(head -c "$count" < <(LC_ALL=C tr -dc "$charset" < /dev/urandom))"

    if [ "${#out}" -ne "$count" ]; then
        die "密码生成失败：期望 ${count} 个字符，实际 ${#out} 个"
    fi

    printf '%s' "$out"
}

main() {
    local charset="$CHARSET_SAFE" length="$DEFAULT_LENGTH" length_set=0

    while [ "$#" -gt 0 ]; do
        case "$1" in
            -s|--safe)   charset="$CHARSET_SAFE"; shift ;;
            -y|--symbol) charset="$CHARSET_SYMBOL"; shift ;;
            -h|--help)   usage; exit 0 ;;
            --)          shift; break ;;
            -*)
                usage >&2
                die "未知选项: $1"
                ;;
            *)
                if [ "$length_set" -eq 1 ]; then
                    usage >&2
                    die "只接受一个长度参数"
                fi
                length="$1"
                length_set=1
                shift
                ;;
        esac
    done

    # "--" 之后的内容只允许是长度。
    if [ "$#" -gt 0 ]; then
        if [ "$length_set" -eq 1 ]; then
            usage >&2
            die "只接受一个长度参数"
        fi
        length="$1"
        length_set=1
        shift
    fi

    if [ "$#" -gt 0 ]; then
        usage >&2
        die "只接受一个长度参数"
    fi

    if ! [[ "$length" =~ ^[1-9][0-9]*$ ]]; then
        die "长度必须是正整数，收到: ${length}"
    fi

    if [ "$length" -gt "$MAX_LENGTH" ]; then
        die "长度不能超过 ${MAX_LENGTH}，收到: ${length}"
    fi

    gen_password "$charset" "$length"
    printf '\n'
}

main "$@"
