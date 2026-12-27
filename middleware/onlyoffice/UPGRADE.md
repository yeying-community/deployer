# ONLYOFFICE Docs 升级与回退

本文面向维护 Document Server 的运维人员。首次部署、镜像基线、专用密钥、网关和 PowerPoint 兼容修复见[部署入口](./README.md)。Project 保存文件权限和历史版本。使用 Warehouse S3 时，应用负责下载、校验和写入文档，文档服务不持有 Warehouse 凭据。

## 确认当前服务

1. 从 Project 的 `/api/system/setting` 读取 `office_public_api_url`。留空时检查同源 `/office/`。在浏览器中核对实际加载的 `api.js`、编辑器框架和 WebSocket 主机。
2. 沿域名、代理、缓存和端口找到实际容器。比对脚本中的 `_dc` 构建号、软件包和容器 ID。相同版本的实例可能生成不同的缓存后缀。若实际流量与预期目录不符，先查清上游和所有接入方。共享服务要协调所有写入方，或另建独立入口。
3. 保存旧 Compose 文件、受控配置、网关配置、证书和密钥的受控引用、镜像摘要、容器 ID 及所有挂载清单。只记录必要信息，不导出含环境变量的完整容器详情。准备可恢复的 Project 数据库、文件元数据和同一恢复点的持久化文件或 S3 对象版本。

在已确认的旧实例目录执行以下只读检查。旧版本使用其他服务名时先核对 `docker compose config --services`。

```bash
docker compose ps -a
docker compose config --images
docker compose port onlyoffice 80
docker compose exec -T onlyoffice dpkg-query -W onlyoffice-documentserver
docker inspect --format '{{.Id}} {{.Image}} {{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}} {{end}}' "$(docker compose ps -q onlyoffice)"
```

## 并行准备候选

- 选择不同目录、Compose 项目名、回环端口和全新卷。示例为 `onlyoffice-v10` 和 `127.0.0.1:18089`。旧模板可能固定容器和卷名，只改端口或 `-p` 无法隔离这些资源。按[初次启动](./README.md#初次启动)生成独立配置，在首次启动前调整实例名和端口。
- 确认镜像摘要、平台、磁盘和内存余量。按清单迁移必要的自定义字体、证书及插件。旧 8.2 使用 PostgreSQL、RabbitMQ 和 Redis，10.0 社区版仅需 Data、日志、缓存及自定义字体卷。不要把旧数据库、队列或活动缓存挂给新版本。
- 候选使用专用随机密钥。确认 Project 支持独立的 `OFFICE_JWT_SECRET` 和最终回调签名校验。现役实例仍在使用旧签名时，先把候选密钥配置到隔离的 Project，保留生产的应用密钥和旧服务签名配置。
- 执行 `./start.sh` 和 `./status.sh`，核对字体初始化、健康检查、编辑器构建号和兼容修复。通过[网关检查](./README.md#nginx-网关)后，使用独立的 Project 数据库、测试账号和 Warehouse 前缀完成下方验收。测量冷启动耗时和资源峰值，检查中文排版、字体及实际使用的插件。
- [Tester 在线文档专项](https://github.com/yeying-community/tester/blob/main/docs/integrations/project-dependency-map.md#project-在线文档)要求文档服务与隔离 Project 双向可达。未启用的四条用例会跳过。只读预览、签名查询和格式转换都不能证明编辑回写已成功。

## 排空和切换

1. 在维护窗口暂停新会话。Project 可在网关临时限制 `/api/file/office/token`，此时新预览也会受影响。保留已有 WebSocket、源文件下载、`/api/file/content/office` 回调及结果下载。
2. 等待最后一位编辑者退出，核对活动连接、未完成的保存、恢复文件、Project 历史和持久化对象。修改过的文档最终回调应为 `status=2`，响应为 `{"error":0}`。必要时比对旧服务最终输出与持久化对象的字节数和 SHA-256。发现未保存内容、错误回调或存储失败时，停止切换并保全现场。
3. 在新会话仍受限时切换文档上游和对应签名配置。核对浏览器入口、回调地址与结果下载根地址。将候选的 `ONLYOFFICE_JWT_SECRET` 原文通过受控通道配置给 Project 的 `OFFICE_JWT_SECRET`，保留 `APP_KEY`。按 [Project 生产升级手册](https://github.com/yeying-community/project/blob/main/docs/operations/deployment/生产升级手册.md)核对迁移和配置缓存，重载所有长驻进程。禁止两个实例同时写同一文档。
4. 先对验收账号开放，检查正式域名、包版本、脚本缓存、签名请求和下方验收项。关闭旧标签页后从新入口进入。通过后解除临时限制，观察首批真实回写、WebSocket 断连、错误率和容器重启。仅在旧实例确认无流量和待保存内容后停机。

### 旧服务停机和备份

在旧目录重新核对容器 ID。先执行镜像提供的停机准备工具，9.4 为 `documentserver-prepare4shutdown.sh`，10.0 为 `documentserver-prepare4shutdown`。例如对已排空的 9.4 执行 `docker compose exec -T onlyoffice documentserver-prepare4shutdown.sh`。再次确认回写完成且没有遗留恢复文件，再正常停止该容器。已安装本目录脚本时可用 `./stop.sh`。不得强杀或删除卷。

停机后冷备全部挂载，包括匿名卷。按现场清单核实 Data、日志、缓存、数据库、队列、字体和自定义文件。校验归档并解包到隔离目录与源文件比对。试恢复时另用新卷、独立容器和端口。保留原容器、镜像、卷和受限配置，按备份策略另行评审清理。

### 检查日常操作目录

若日常目录通过符号链接指向新实例，在实际目录和链接目录分别检查以下结果。

```bash
./status.sh
docker compose ps -q onlyoffice
docker compose --dry-run up -d
```

两处应定位到同一容器。没有配置变更时，模拟启动均应显示 `Running`。若只有链接目录提示 `Recreate`，检查脚本绑定挂载解析出的绝对路径。可在该实例私有的 `.env` 内将 `COMPOSE_FILE` 指向实际目录中的 Compose 文件，再复核两处结果。复制配置时重新核对路径和项目名，避免误操作其他实例。旧目录保留原项目名，确认 `docker compose ps -a` 仍能定位已停止的容器。

## 验收与回退

| 关口 | 应看到的结果 |
| --- | --- |
| 打开 | 正式入口命中目标实例，脚本和静态资源正常，WebSocket 返回 101 并能收到帧。 |
| 保存 | 在专用 DOCX、XLSX、PPTX 中输入不同标记。最后一位编辑者关闭后各新增一版，独立下载核对内容和大小，重开并预览历史。未修改关闭或中间通知不应增加版本。 |
| 协作 | 两名成员各自修改。第一人退出时不产生提前保存，最后关闭后可读到两人的更改。只读成员不能修改。 |
| 兼容 | 使用已有文档的副本核对多版本、中文字体和 PowerPoint 冷启动。CSV、TSV、旧二进制格式、宏及大文件按实际需求另测。 |

遇到回调拒绝、重开丢失内容、历史被覆盖、构建号混用、持续超时或资源不足，立即暂停新会话，保留回调与下载通路。

- **尚无新写入**。先确认原实例可恢复并通过健康检查，再一并恢复入口、网关上游和配套签名配置，重载 Project。已泄露的密钥或公开占位值必须更换，回退不要求降低 Project 版本。
- **已有新写入**。先排空新服务，保护新历史、Warehouse 对象和恢复文件，建立新的恢复点。确认旧服务能读取已提交的最新文档并继续保存。不得用切换前的数据库、文件或卷覆盖新写入。无法确认内容完整时保持暂停，按文档逐项核对。
- 回退后重新执行同一套验收，核对日常部署目录和实际流量。9.4 演练副本启用[PowerPoint 兼容修复](./README.md#powerpoint-依赖兼容)并核对独立备份。只改目录链接不会切换流量。

## 2026-12-27 升级记录

生产从 `9.4.0-129` 切换到 Linux AMD64 的 `10.0.0-169`。两个实例使用不同的 Compose 项目、回环端口和卷。Project 服务版本为 `0.0.52`。以下均为北京时间。

- 旧实例无活动连接，最后一次 Excel 输出与 Warehouse 对象的摘要一致。候选健康、字体初始化和 PowerPoint 修复检查通过。
- 暂停新签发编辑器令牌，启用 WebSocket 转发并同步切换上游与 Office 专用密钥。Project 应用密钥保持不变。正式入口的签名版本查询和三种空白模板转 PDF 通过后恢复入口，切换脚本用时约 20 秒。
- 21:49 原 9.4 容器正常退出，退出码 0，旧端口关闭。保留了原容器和五个卷。冷备归档校验、隔离目录解包比对与最后一次输出文件摘要比对均通过。未在生产重启旧服务演练回退。
- 原部署目录指向新实例。固定 Compose 文件实际路径后，两个目录的模拟启动均显示 `Running`。容器 ID 未变，重启次数为 0。
- 停机后，三个独立浏览器上下文均收到文档就绪事件和 WebSocket 数据。生产验证使用公开空白模板，未向生产文件柜写入文档。隔离环境已验证真实编辑、回写和双人协作，生产首笔真实保存仍需单独核对。
