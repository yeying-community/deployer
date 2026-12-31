# 统一升级

本目录只负责服务节点上的运行时升级，包括服务模块切换、静态站点部署、升级配置和项目升级钩子。打包、WebDAV 制品传输和 manifest 校验由 [`../package/README.md`](../package/README.md) 负责。

跨项目安装包契约见 [`../../specification/PACKAGING.md`](../../specification/PACKAGING.md)，升级流程见 [`../../specification/UPGRADE.md`](../../specification/UPGRADE.md)。当前统一升级的服务模块为 `chat`、`node`、`project`、`router`、`social`、`warehouse` 和 `billing`。静态站点只会在 `static-units.conf` 配置后参与升级；desktop artifact 当前不会由升级器部署。

静态站点统一部署到 `/opt/deploy/static/<site_id>`，Web 服务器 root 指向 `current`，版本包保存在 `releases/`。启用站点前，先将 vhost root 迁移至标准 `current` 目录；warehouse 的 `/usr/share/nginx/html/webdav` 仍需单独迁移。

制品单元名按用途区分：服务包为 `<module>-service`，Web 静态包为 `<site>-web`，桌面包为 `<product>-desktop`。服务模块名单仍填写运行模块名（如 `chat`），manifest 的 `service_target.module` 将 `chat-service` 映射到 `/opt/deploy/chat`。升级器严格按新 unit 名称识别包和版本目录；升级旧部署前需先按新命名迁移当前 release 目录及静态 unit 配置。

## 首次配置

在服务部署节点执行：

```bash
cd /root/code/deployer/operator/upgrade
cp upgrade-modules.conf.template upgrade-modules.conf
cp static-units.conf.template static-units.conf
cp .env.template .env
chmod 600 .env
```

`upgrade-modules.conf` 是允许参与本轮部署检查的服务名单。服务已经部署时按版本升级处理；服务目录不存在时，直接从终端运行 `upgrade.sh` 会先询问是否执行首次部署。非交互任务会安全跳过首次部署并返回失败状态，避免在没有人工确认的情况下解压或启动新服务。纯静态升级可以不创建该文件，但 `static-units.conf` 必须至少有一条有效站点配置。配置了服务名单时，`upgrade.sh` 仍会检查名单中的每个服务。

`static-units.conf` 每行使用 `repository unit_id site_id health_base_url` 格式。`unit_id` 必须以 `-web` 结尾，`site_id` 保持 Nginx 实际站点 ID。只有在 vhost 已指向 `/opt/deploy/static/<site_id>/current` 且健康 URL 能从该节点访问后，才启用对应行。

`.env` 保存本机 WebDAV 凭据和升级行为配置，不要提交到 Git。常用配置项：

- `WEBDAV_PACKAGE_BASE_URL`、`WEBDAV_PACKAGE_AK`、`WEBDAV_PACKAGE_SK`：制品目录和凭据。
- `HEALTH_CHECK_INITIAL_WAIT_SECONDS`：启动后第一次健康检查前等待的秒数，默认 `0`。
- `WAIT_SECONDS`、`RETRY_TIMES`：健康检查失败后的重试间隔和次数，默认 `2` 秒和 `10` 次。
- `FILE_VERIFY`：可选 `sha256sum` 或 `md5sum`；为空时不使用 sidecar 校验文件。
- `NOTIFY_DINGDING`、`NOTIFY_FEISHU`、`NOTIFY_SAME_VERSION`：通知开关。

升级节点必须能访问 WebDAV，并能读写 `/opt/package`、`/opt/deploy`、`/opt/logs` 及服务启停所需资源。首次部署确认后，脚本会解压目标版本，跳过依赖旧版本目录的升级钩子，尝试执行 `scripts/starter.sh start`，并在启动或健康检查失败时保留目标目录和活动软链接。失败时会在版本目录写入 `.first-install-pending` 标记，操作者补充配置后可以直接重新运行 `upgrade.sh` 重试同一版本，成功后标记会清除。也可以直接运行 `scripts/starter.sh start`。首次部署仍然需要操作者准备数据库、外部服务和生产配置。

部署仓库时，`operator/package/transfer_packages.sh` 和 `operator/package/package_manifest.sh` 必须与本目录一同存在。升级脚本会把本机 `upgrade/.env` 路径传给共享传输脚本，因此升级节点无需另配打包目录的凭据文件。

## 执行升级

升级前确认目标制品已由打包流程发布到 WebDAV，并且本机配置名单正确：

```bash
cd /root/code/deployer/operator/upgrade
./upgrade.sh
```

每次运行都会在终端打印详细日志路径，默认是 `/opt/logs/upgrade.log`。服务启停、健康检查、静态站点部署和制品下载的脚本输出也会写入该日志。

远程服务包版本只有严格高于本地版本时才会升级。静态 artifact 按 `static-units.conf` 中的站点选择，manifest 与归档校验通过后原子切换 `current`；HTTP 健康检查失败时会恢复旧链接。升级结果查看：

```bash
less /opt/logs/upgrade.log
readlink -f /opt/deploy/<module>
cd /opt/deploy/<module>
bash scripts/health-check.sh --level all
```

### 只下载安装包

如果只需要把最新制品预先下载到 `/opt/package`，不执行解压、停服、切换软链接或静态发布，使用：

```bash
cd /root/code/deployer/operator/upgrade
./upgrade.sh --download-only
```

该模式会：

- 对 `upgrade-modules.conf` 中的每个服务模块选择远端最新服务包并下载到 `/opt/package`；
- 配置了 `FILE_VERIFY` 时同时下载校验文件并完成校验；
- 按 `static-units.conf` 下载 release manifest 及其引用的静态制品，并执行 manifest 校验；
- 不执行解压、项目升级钩子、服务启停、健康检查、软链接更新和配置备份。

下载结果同样写入 `/opt/logs/upgrade.log`。该模式与正常升级共用 `/tmp/operator-upgrade.lock`，升级任务运行期间不会并发执行。

如果同一升级任务已经运行，脚本会跳过本轮。可用以下命令判断锁当前是否可获取：

```bash
flock -n /tmp/operator-upgrade.lock -c true
```

退出码 `0` 表示锁当前空闲；否则可用 `fuser -v /tmp/operator-upgrade.lock` 查找打开文件的进程，并核实其运行目录。`fuser` 只能显示打开文件的进程，不能单独证明进程持有锁；锁文件中的 PID 也不能作为锁状态依据。

`upgrade.sh` 启动目标服务时保留当前终端的标准输入，并将输出同时写入终端和 `/opt/logs/upgrade.log`。如果启动脚本需要交互输入（例如 node 的 secrets vault 密码），必须从前台交互终端升级；非交互定时任务不能完成这类提示。

## 升级由 systemd 托管的服务

对于已安装并运行的服务，在 `upgrade-modules.conf` 中按升级顺序登记模块名，并在 `.env` 中显式配置对应的单元。例如同一台机器部署 Orchestrator 和 Hub 时可使用以下设置。

```bash
FILE_VERIFY="sha256sum"
UPGRADE_SYSTEMD_UNITS="orchestrator=orchestrator.service orchestrator-hub=orchestrator-machine-hub.service"
```

未映射的模块继续走通用流程。映射只适用于 Linux，要求单元的 `WorkingDirectory` 为 `/opt/deploy/<模块名>` 活动链接，启动命令也必须从该链接解析版本。服务应在主进程退出时及时结束。初次安装和单元配置由运维完成。部署升级器时将 `upgrade_systemd_service.sh` 与 `upgrade.sh` 一起更新。

该模式要求服务包的 `prepare`、`copy-config` 和 `post-copy` 可在旧服务运行时执行，只复制静态配置，持久化数据放在版本目录外。升级器在私有目录校验 SHA-256，完成三个阶段后由 systemd 停服，原子切换链接并启动。健康检查、冒烟测试和 `finalize` 全部成功后确认升级。切换失败时恢复原链接、启动旧单元并再次验收。日志中退出码 21 表示恢复失败，需要立即人工处置。回退只涉及当前服务和链接，数据库迁移必须兼容旧版本。此模式不执行通用配置上传步骤。

## 项目升级钩子

纳入统一升级流程的每个安装包必须包含可执行的 `scripts/upgrade.sh`，接口固定为：

```bash
bash scripts/upgrade.sh <prepare|copy-config|post-copy|finalize> <current-dir> <target-dir>
```

四个阶段均由目标版本安装包中的脚本执行：

1. `prepare`：停止服务前执行项目定制准备动作。
2. `copy-config`：停止旧服务后、通用启动前迁移项目配置。
3. `post-copy`：配置迁移后、启动服务前执行静态资源发布或其他动作。
4. `finalize`：健康检查后、更新 `/opt/deploy/<module>` 软链接前执行收尾动作。

正常情况下每个阶段返回 `0`。只有 `prepare` 可以返回 `10`，表示本次只执行项目定制动作，跳过通用的停止服务、配置迁移、启动服务和健康检查；之后仍会调用 `post-copy`、`finalize`，并更新模块软链接。其他非零退出码都会使该模块升级失败。

通用服务流程依次为：下载并校验制品、解压到 `/opt/deploy/<module>-service-v...`、执行 `prepare`、优雅停止旧服务并确认进程退出、执行 `copy-config`、执行 `post-copy`、启动新服务、执行 `health-check.sh --level all`（如果目标包提供）、执行 `finalize`、更新 `/opt/deploy/<module>` 软链接，最后尝试备份和上传配置。首次部署没有旧版本目录，因此会跳过四个升级钩子和停止旧服务，显式调用 `scripts/starter.sh start`，在启动失败时保留已解压目录并更新活动软链接。同一版本存在 `.first-install-pending` 标记时，后续运行会重试首次启动流程，成功后清除标记。

当前项目定制行为如下：

- `chat`、`project`、`router`：在 `copy-config` 复制环境或 YAML 配置。
- `node`：在 `copy-config` 迁移 `config.js` 和加密 secrets vault，但不复制 `secrets.passwordFile`。如果目标环境没有有效密码文件，目标 `starter.sh` 会在当前终端安全提示输入密码；密码不会回显，也不会写入升级日志。无人值守升级必须由 node 自身提供安全的非交互凭据来源。
- `billing`：在 `copy-config` 复制 `config.yaml`。
- `social`：在 `copy-config` 复制 `config/`，在 `post-copy` 发布 `web/dist` 并重启 Nginx。
- `warehouse`：在 `copy-config` 复制 `config.yaml`。WebDAV 前端是独立 `warehouse-web` 静态单元，由 `static-units.conf` 控制，与 warehouse 后端服务互不影响。

## 回退和验证

服务升级失败后先查看日志、当前软链接和进程状态，再决定重试或手动回退；服务模块不会自动降级。若失败发生在新服务启动之后、软链接更新之前，实际运行目录可能已经是目标版本，而 `/opt/deploy/<module>` 仍指向旧目录。静态站点在 HTTP 检查失败时会自动恢复之前的 `current` 指向。

升级后检查 `/opt/logs/upgrade.log`、进程、端口和核心功能。静态站点还应确认 `readlink -f /opt/deploy/static/<site_id>/current` 指向目标版本，并通过 `static-units.conf` 中的健康 URL 检查入口。warehouse WebDAV 前端迁移到标准静态目录后，也通过此流程部署；迁移前不要启用 warehouse 的静态配置行。

升级目标配置和静态部署回归测试：

```bash
bash operator/upgrade/tests/test_upgrade_target_config.sh
bash operator/upgrade/tests/test_download_only.sh
bash operator/upgrade/tests/test_deploy_static_artifact.sh
bash operator/upgrade/tests/test_log_path.sh
```
