# ONLYOFFICE Docs 社区版

Project 通过独立的 Document Server 打开文件。使用 Warehouse 时，Project 下载最终版本并通过 S3 接口持久化，文档服务无需配置对象存储凭据。在最后一位编辑者退出并完成回调前，文档服务可能持有尚未回写的编辑内容。

当前基线为官方 `onlyoffice/documentserver:10.0.0.1`，软件包 `10.0.0-169`。默认镜像按 [Compose 文件](./docker-compose.yml) 中的多架构摘要固定，支持 Linux ARM64 和 AMD64。升级依据见[官方版本说明](https://github.com/ONLYOFFICE/DocumentServer/releases/tag/v10.0.0)和[官方 Docker 升级文档](https://helpcenter.onlyoffice.com/docs/installation/docs-community-update-docker.aspx)。

## 初次启动

依赖 Docker、支持 `up --wait` 的 Docker Compose、Bash、Python 3 和 curl。以下命令只用于没有 `.env` 的新目录，自动生成专用随机密钥。已有部署先读[已有实例升级](#已有实例升级)。

```bash
umask 077
python3 - <<'PY'
from pathlib import Path
import secrets
template = Path('.env.template').read_text()
with Path('.env').open('x') as output:
    output.write(template.replace('ONLYOFFICE_JWT_SECRET=\n', 'ONLYOFFICE_JWT_SECRET=' + secrets.token_hex(32) + '\n'))
PY
docker compose config --quiet
docker compose config --images
./start.sh
./status.sh
```

通过部署使用的密钥管理方式，将 `ONLYOFFICE_JWT_SECRET` 的完整字符串同时配置为 Project 的 `OFFICE_JWT_SECRET`。请勿复制 Project 的 `APP_KEY`，也不要将完整 `.env`、展开后的 Compose 配置或包含签名地址的请求日志上传到任务、报告和仓库。Project 需要支持该独立配置，并在变更后重新加载 LaravelS。

| 配置项 | 约定 |
| --- | --- |
| `ONLYOFFICE_INSTANCE` | 默认为模板中的 `onlyoffice-v10`。每套实例使用不同名称，Compose 自动隔离网络和数据卷。禁止复用旧版 `onlyoffice` 项目名或通过 `-p` 覆盖为旧名。 |
| `ONLYOFFICE_VERSION` | 留空使用 Compose 固定的 10.0.0.1。回退演练可用下文列出的 9.4.0 镜像。启动脚本逐项核对标签与摘要。 |
| `ONLYOFFICE_BIND_ADDRESS` / `ONLYOFFICE_PORT` | 默认 `127.0.0.1` / `18088`。并行验证选择空闲端口，例如 `18089`。跨主机通过受控的 HTTPS 网关接入。 |
| `ONLYOFFICE_JWT_SECRET` | 必填。建议使用 32 个随机字节的十六进制编码。启动检查会拒绝过短的值和旧模板公开示例。 |
| `ONLYOFFICE_JWT_HEADER` / `ONLYOFFICE_JWT_IN_BODY` | 保持 `Authorization` / `true`。Project 的最终回调支持正文签名和标准 Bearer 头。 |
| `ONLYOFFICE_COLORPALETTE_FIX` | 默认 `true`，为 PowerPoint 添加明确的模块依赖。仅接受 `true` 或 `false`。 |

## 就绪和停机

- `./start.sh` 先检查生效配置、镜像和密钥，再等待 Docker 报告健康。官方镜像启动 Nginx 后会生成字体和静态缓存，并重启文档进程。初次 `/healthcheck` 返回 `true` 时仍可能处于初始化阶段。Docker 启动宽限期为 5 分钟，Compose 等待上限为 420 秒。提前完成初始化可提前通过。
- `./status.sh` 检查容器健康、已发布端口的 `/healthcheck` 正文和 `api.js` 的构建号。示例入口为 `http://127.0.0.1:18088/web-apps/apps/api/documents/api.js`。探测端口成功或欢迎页可见都不足以放行编辑。
- Docker 发布端口不受健康状态自动拦截。网关须在 `./start.sh` 成功且旧写入已排空后才放行新会话。自动重启也要重新检查就绪。若超过等待时间，保留现场，检查字体目录、磁盘和 `docker compose ps`，切勿用固定等待秒数替代检查。
- 停机前先暂停新会话，保留下载与回调通路。等最后一位编辑者关闭，核对 Project 已生成最新版本，再执行 `./stop.sh`。容器的停机工具在 10.0 为 `documentserver-prepare4shutdown`，9.4 为 `documentserver-prepare4shutdown.sh`。脚本保留容器、网络和卷，后续仍用 `./start.sh` 启动。
- 10.0 社区版使用内存运行模式，转换在文档服务进程内完成。不能靠重启后复用卷恢复未回写的活动会话。异常断电后先核查 Project 历史和文档服务恢复文件，再恢复编辑。

### PowerPoint 依赖兼容

在软件包 `10.0.0-169` 和 `9.4.0-129` 中，首次加载 PowerPoint 时可能出现 `ColorPaletteExt.js` 在 `BaseView` 初始化前调用 `extend` 的错误。[容器入口](./onlyoffice-entrypoint.sh) 在启动厂商脚本前运行[兼容修复](./fix-colorpalette-module-order.sh)。它通过 `dpkg-query` 识别软件包，校验上游源码，再显式声明 `common/main/lib/component/BaseView` 依赖。脚本和解压后的 gzip 内容都要匹配已经核验的 SHA-256。

原版文件保存在持久卷 `/var/www/onlyoffice/Data/.private/yeying-colorpalette-fix/<build>/`。上游首次启动尚无 gzip 时，由原版源码生成。缺少 Data 挂载、备份残缺、未知软件包或文件摘要不符均阻止启动。`./status.sh` 会只读核对备份与当前文件。8.2 不能使用此入口。

需要验证原版行为时，先排空会话，在独立实例的 `.env` 中将 `ONLYOFFICE_COLORPALETTE_FIX=false`，运行 `./start.sh` 并检查状态。改回 `true` 后重复此步骤。更新绑定挂载的入口或修复脚本时，Compose 可能沿用旧容器，排空后使用 `./start.sh --force-recreate` 保留卷并重建。复核浏览器缓存、首次打开和历史预览。每次更换镜像须重新审阅依赖和文件摘要，若上游已修复则移除对应兼容代码。

回退演练使用独立目录、不同的实例名、端口和卷，在该目录的 `.env` 中配置下列值，不能直接改写现役实例的版本。

```dotenv
ONLYOFFICE_VERSION=9.4.0@sha256:e3da62a847b9a5d51a11f73cfea1d9c13c3be3809614490d4edddcf01dcf919b
```

## Project 接入

浏览器可以使用独立 HTTPS 域名，也可以将 `OFFICE_PUBLIC_API_URL` 留空走同源 `/office/`。独立域名必须能访问脚本、编辑器资源和 WebSocket。Project 后端将 `OFFICE_INTERNAL_DOCUMENT_BASE` 配成实际文档服务的根地址，文档服务使用 `OFFICE_INTERNAL_API_BASE` 访问 Project 文件接口和保存回调。容器里的 `127.0.0.1` 指向容器自身。

同源部署在 Nginx `http` 块内定义连接映射，再把下方 `location` 放入 Project 的对应 `server` 块。假定 Nginx 位于部署宿主机并终止 TLS，容器化网关需换用受控网络中实际可达的上游地址。若网关直接提供 Project 的静态文件，还要在 `http` 中加载发行版的 `mime.types`。核对 JavaScript 和 CSS 的响应类型，避免浏览器因脚本返回 `text/plain` 而停在空白页。

```nginx
map $http_upgrade $office_connection {
    default upgrade;
    ''      close;
}

# Inside the Project server block
location ^~ /office/ {
    proxy_pass http://127.0.0.1:18088/;
    proxy_http_version 1.1;
    proxy_set_header Host $http_host;
    proxy_set_header X-Forwarded-Host $http_host/office;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $office_connection;
    proxy_read_timeout 3600s;
}
```

网关必须正确设置可信 Host，访问日志应去除回调查询参数。保持 JWT 和默认网络过滤开启。验收时需通过 Project 编辑 DOCX、XLSX 和 PPTX，关闭后独立下载检查写入内容，再重新打开并查看历史版本。CSV、TSV、旧二进制 Office 格式和自定义字体另行验证。

## 已有实例升级

1. 先比对 Project 实际下发的 `office_public_api_url`、浏览器加载的脚本构建号、网关转发目标和服务器内软件包。若不一致，查明真实流量路径后再切换。不要仅凭相同的目录名判定生产目标。
2. 保存旧 Compose、受控配置、旧镜像摘要、容器 ID 和所有挂载清单。先在新目录以独立项目名、端口和新卷启动候选版本。原模板有固定容器和卷名，仅修改端口或 `-p` 不能隔离这些旧资源。
3. 旧 8.2 实例使用 PostgreSQL、RabbitMQ 和 Redis。10.0 社区版不启动这些内置服务。新实例只挂载 Data、日志、缓存和自定义字体。按清单迁移必要的字体、证书和自定义资源，禁止向新版本直接挂载旧数据库、队列或活动缓存。
4. 完成候选实例联调，再关闭新增编辑入口，排空旧会话并验证回写。按旧镜像实际版本使用 `documentserver-prepare4shutdown.sh` 或 `documentserver-prepare4shutdown`。旧实例停止后冷备全部卷及匿名挂载，核验并在隔离环境试恢复。保留旧实例和独立的 Project 数据备份。
5. 受控切换反代和两端配套设置，先用专用文档验收，再开放写入。若回调失败、重开丢失修改或出现构建号混用，先冻结新写入，保留新版本、Warehouse S3 对象和恢复文件，再恢复上一套可用的服务与配置。回退到本手册已复测的 9.4.0-129 时仍启用 PowerPoint 兼容修复并核对其单独备份。旧实例的公开占位密钥不能用于回退上线。

完整放行和回退步骤见 [Project 的 ONLYOFFICE 升级手册](https://github.com/yeying-community/project/blob/main/docs/operations/deployment/ONLYOFFICE升级手册.md)。
