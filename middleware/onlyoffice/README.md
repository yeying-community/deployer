# ONLYOFFICE Docs 社区版

Project 通过独立的 Document Server 打开文件。使用 Warehouse 时，Project 下载最终版本并通过 S3 接口持久化，文档服务无需配置对象存储凭据。在最后一位编辑者退出并完成回调前，文档服务可能持有尚未回写的编辑内容。

当前基线为官方 `onlyoffice/documentserver:10.0.0.1`，软件包 `10.0.0-169`。默认镜像按 [Compose 文件](./docker-compose.yml) 中的多架构摘要固定，支持 Linux ARM64 和 AMD64。升级依据见[官方版本说明](https://github.com/ONLYOFFICE/DocumentServer/releases/tag/v10.0.0)和[官方 Docker 升级文档](https://helpcenter.onlyoffice.com/docs/installation/docs-community-update-docker.aspx)。

新实例从[初次启动](#初次启动)开始。已有服务先读[升级与回退](./UPGRADE.md)，其中包含切换前检查、排空、冷备、恢复和[最近一次升级记录](./UPGRADE.md#2026-12-27-升级记录)。

## 初次启动

依赖 Docker、支持 `up --wait` 的 Docker Compose、Bash、Python 3 和 curl。在新实例的 Compose 目录生成配置和专用随机密钥。已有 `.env` 时停止操作，先核对实例归属。使用 pyenv 的开发机先执行 `pyenv exec python3 --version`，并将下方的 `python3 -` 换成 `pyenv exec python3 -`。

```bash
(
umask 077
python3 - <<'PY'
from pathlib import Path
import secrets
template = Path('.env.template').read_text()
placeholder = 'ONLYOFFICE_JWT_SECRET=\n'
if template.count(placeholder) != 1:
    raise SystemExit('Check the JWT placeholder in .env.template')
with Path('.env').open('x') as output:
    output.write(template.replace(placeholder, 'ONLYOFFICE_JWT_SECRET=' + secrets.token_hex(32) + '\n'))
PY
)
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

生成成功后，在 `.env` 中核对实例名和监听端口。并行升级时必须先改成独立的名称和空闲端口。执行以下检查，确认镜像及摘要符合预期后再运行 `./start.sh`。启动脚本会自动调用 `./status.sh`。

```bash
docker compose config --quiet && docker compose config --images
```

## 就绪和停机

- `./start.sh` 先检查生效配置、镜像和密钥，再等待 Docker 报告健康。官方镜像启动 Nginx 后会生成字体和静态缓存，并重启文档进程。初次 `/healthcheck` 返回 `true` 时仍可能处于初始化阶段。Docker 启动宽限期为 5 分钟，Compose 等待上限为 420 秒。提前完成初始化可提前通过。
- `./status.sh` 检查容器健康、已发布端口的 `/healthcheck` 正文和 `api.js` 的构建号。示例入口为 `http://127.0.0.1:18088/web-apps/apps/api/documents/api.js`。探测端口成功或欢迎页可见都不足以放行编辑。
- Docker 发布端口不受健康状态自动拦截。网关须在 `./start.sh` 成功且旧写入已排空后才放行新会话。自动重启也要重新检查就绪。若超过等待时间，保留现场，检查字体目录、磁盘和 `docker compose ps`，切勿用固定等待秒数替代检查。
- 停机前先暂停新会话，保留下载与回调通路。等最后一位编辑者关闭，核对 Project 已生成最新版本，再按[旧服务停机和备份](./UPGRADE.md#旧服务停机和备份)执行对应版本的停机准备工具。`./stop.sh` 只调用 Compose 停止容器，保留容器、网络和卷，后续仍用 `./start.sh` 启动。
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

Project 负责文件权限、签发编辑器配置和保存结果。接入方的配置说明见 [Project 外部系统集成](https://github.com/yeying-community/project/tree/main/docs/integrations)，业务验收见 [Office 与图表预览编辑](https://github.com/yeying-community/project/blob/main/docs/business/files/Office与图表预览编辑.md)。

### Nginx 网关

以下示例假定 Nginx 与 Document Server 同机，由网关终止 TLS。端口替换成实际实例的回环端口。容器化网关使用受控网络内可达的上游地址。在 `http` 块定义一次连接映射和日志格式，再根据入口选用对应的 `location`。已有同名变量时复用或改名。

```nginx
map $http_upgrade $office_connection {
    default upgrade;
    ''      close;
}

log_format office_no_args '$remote_addr [$time_local] "$request_method $uri $server_protocol" '
                          '$status $body_bytes_sent $request_time';
```

**独立域名**使用专用的 HTTPS 虚拟主机。下方片段放入该主机的 `server` 块，外部地址使用域名根路径。

```nginx
location / {
    proxy_pass http://127.0.0.1:18088;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Host $host;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $office_connection;
    proxy_read_timeout 3600s;
    access_log /var/log/nginx/onlyoffice.access.log office_no_args;
}
```

**同源路径**使用 Project 的 HTTPS 虚拟主机。下方片段放入 Project 的 `server` 块。上游地址末尾的斜线用于移除外部 `/office/` 前缀，转发头保留浏览器看到的路径。

```nginx
location ^~ /office/ {
    proxy_pass http://127.0.0.1:18088/;
    proxy_http_version 1.1;
    proxy_set_header Host $http_host;
    proxy_set_header X-Forwarded-Host $http_host/office;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $office_connection;
    proxy_read_timeout 3600s;
    access_log /var/log/nginx/onlyoffice.access.log office_no_args;
}
```

- 仅接收可信主机名。独立域名的嵌入策略应允许实际 Project 来源。网关直接提供静态资源时，在 `http` 中加载发行版的 `mime.types`，核对 JavaScript 和 CSS 的响应类型。
- 确认日志目录存在。文件读取、缓存和回调 URL 可能包含凭据。各层转发保留参数和请求体，访问日志排除查询参数、完整请求行、Referer 和凭据。保持 JWT、证书校验及默认网络过滤开启。
- 先运行 `nginx -t` 再重载。用新浏览器上下文检查编辑器脚本构建号、`onDocumentReady`、文档 WebSocket 的 HTTP 101 和接收帧。轮询也能打开页面，单看页面无法判断 WebSocket 是否工作。

## 已有实例升级

按[升级与回退手册](./UPGRADE.md)准备独立候选，核实网关与签名、排空旧会话并核对最终保存。切换失败时，先确认有没有新写入，再按对应步骤恢复。
