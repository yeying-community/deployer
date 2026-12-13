# scripts

仓库通用辅助脚本。所有脚本都只依赖系统自带工具（`bash`、`openssl`、`od`、`tr`、`head`），
在 Linux 和 macOS 上均可直接运行。

## generate_key.sh

生成随机密钥（Key / Secret）。

```bash
./scripts/generate_key.sh [选项] [长度]
```

| 选项 | 说明 |
| --- | --- |
| `-b, --base64` | 输出 base64 编码的随机数据（默认） |
| `-x, --hex` | 输出十六进制编码的随机数据 |
| `-c, --chars` | 输出随机字符串（字母、数字、`.` `_` `-`） |
| `-h, --help` | 显示帮助并退出 |

长度默认为 `32`。在 `base64` / `hex` 模式下长度表示**随机字节数**，
在 `chars` 模式下表示**字符数**。

```bash
APP_KEY=$(./scripts/generate_key.sh 32)        # 32 字节随机数据的 base64
SECRET=$(./scripts/generate_key.sh --hex 16)   # 16 字节随机数据的十六进制
TOKEN=$(./scripts/generate_key.sh --chars 24)  # 24 个字符的随机串
```

## generate_password.sh

生成随机密码。

```bash
./scripts/generate_password.sh [选项] [长度]
```

| 选项 | 说明 |
| --- | --- |
| `-s, --safe` | 安全字符集：字母、数字、`.` `_` `-`（默认） |
| `-y, --symbol` | 带符号字符集：在安全字符集上增加 `!` `@` `#` `%` `^` `&` `*` `+` `=` |
| `-h, --help` | 显示帮助并退出 |

长度默认为 `32`，表示密码字符数。

```bash
PASSWORD=$(./scripts/generate_password.sh 24)        # 安全字符集
SECRET=$(./scripts/generate_password.sh --symbol 32) # 带符号字符集
```

## 约定

- 脚本只把生成结果输出到标准输出，不带任何说明文字，可以直接用 `$(...)` 捕获；
  参数或长度不合法时，错误信息输出到标准错误并以非 0 退出码结束。
- `--safe` 字符集不含 shell / YAML / `.env` 的特殊字符，可以不加引号直接写入
  `.env`、`docker-compose.yml` 或配置文件。需要更高强度时再使用 `--symbol`，
  并注意在目标格式中做转义。
- `generate_key.sh` 的输出是单行，不含换行符，可直接赋值给 `.env` 中的变量。
- 字符集中的 `-` 一律放在末尾，避免被 `tr` 解析成区间运算符。
