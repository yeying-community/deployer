#!/usr/bin/env bash
#
# 生成随机密钥（Key / Secret），结果直接输出到标准输出，不带任何说明文字，
# 方便用 $(...) 捕获，或者直接粘贴到 .env / docker-compose / 配置文件里。
#
# 用法:
#   generate_key.sh [选项] [长度]
#
# 长度语义随模式变化：
#   --base64 (默认)  长度表示「随机字节数」，输出 base64 编码（约为长度的 4/3 倍字符）
#   --hex            长度表示「随机字节数」，输出十六进制（2 倍字符）
#   --chars          长度表示「字符数」，输出字母数字与 . _ - 组成的随机串
#
# 示例:
#   APP_KEY=$(./scripts/generate_key.sh 32)       # 32 字节随机数据的 base64
#   SECRET=$(./scripts/generate_key.sh --hex 16)  # 16 字节随机数据的十六进制
#   TOKEN=$(./scripts/generate_key.sh --chars 24) # 24 个字符的随机串

set -euo pipefail

readonly DEFAULT_LENGTH=32
readonly MAX_LENGTH=65536

# 字符集里的 '-' 一律放在末尾，避免被 tr 解析成区间运算符。
readonly CHARSET_SAFE='A-Za-z0-9_.-'

usage() {
    cat <<'EOF'
用法: generate_key.sh [选项] [长度]

生成随机密钥并输出到标准输出（只输出密钥本身，不带说明文字）。

选项:
  -b, --base64   输出 base64 编码的随机数据（默认模式）
  -x, --hex      输出十六进制编码的随机数据
  -c, --chars    输出随机字符串（字母、数字、. _ -）
  -h, --help     显示本帮助并退出

长度:
  默认为 32。base64/hex 模式下表示「随机字节数」，chars 模式下表示「字符数」。

示例:
  APP_KEY=$(./scripts/generate_key.sh 32)
  SECRET=$(./scripts/generate_key.sh --hex 16)
  TOKEN=$(./scripts/generate_key.sh --chars 24)
EOF
}

die() {
    printf '错误: %s\n' "$*" >&2
    exit 1
}

# 输出 base64 编码的随机数据（单行，不含换行）。
gen_base64() {
    local count="$1" out=""

    if command -v openssl >/dev/null 2>&1; then
        out="$(openssl rand -base64 "$count")"
    elif command -v base64 >/dev/null 2>&1; then
        out="$(head -c "$count" /dev/urandom | base64)"
    else
        die "需要 openssl 或 base64 命令"
    fi

    # openssl 在 64 字符处换行，统一去掉所有换行。
    printf '%s' "$out" | tr -d '\n'
}

# 输出十六进制编码的随机数据（单行，小写）。
gen_hex() {
    local count="$1" out=""

    if command -v openssl >/dev/null 2>&1; then
        out="$(openssl rand -hex "$count")"
    elif command -v od >/dev/null 2>&1; then
        out="$(head -c "$count" /dev/urandom | od -An -tx1 -v | tr -d ' \n')"
    else
        die "需要 openssl 或 od 命令"
    fi

    printf '%s' "$out" | tr -d '\n'
}

# 输出指定长度的随机字符串（字母、数字、. _ -）。
gen_chars() {
    local count="$1" out

    # 用进程替换代替管道，避免 head 提前退出导致 tr 收到 SIGPIPE。
    out="$(head -c "$count" < <(LC_ALL=C tr -dc "$CHARSET_SAFE" < /dev/urandom))"

    if [ "${#out}" -ne "$count" ]; then
        die "随机串生成失败：期望 ${count} 个字符，实际 ${#out} 个"
    fi

    printf '%s' "$out"
}

main() {
    local mode="base64" length="$DEFAULT_LENGTH" length_set=0

    while [ "$#" -gt 0 ]; do
        case "$1" in
            -b|--base64) mode="base64"; shift ;;
            -x|--hex)    mode="hex"; shift ;;
            -c|--chars)  mode="chars"; shift ;;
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

    case "$mode" in
        base64) gen_base64 "$length" ;;
        hex)    gen_hex "$length" ;;
        chars)  gen_chars "$length" ;;
    esac

    printf '\n'
}

main "$@"
