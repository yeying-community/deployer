# 运维脚本

此目录用于存放社区项目的编译、升级、监控、备份、通知和变更辅助脚本。

打包和升级分别由 [`package/README.md`](./package/README.md) 与
[`upgrade/README.md`](./upgrade/README.md) 说明：前者负责创建、校验和发布制品；后者负责在服务节点部署制品。
跨项目的正式规范见
[`../specification/UPGRADE.md`](../specification/UPGRADE.md) 和
[`../specification/PACKAGING.md`](../specification/PACKAGING.md)。

社区项目的 ERROR 日志巡检由各机安装的 [yeying-deployer](https://github.com/yeying-community/marketplace/blob/main/skills/yeying-deployer/README_CN.md) 直接执行。已有巡检任务的主机请在更新本仓库前，按 [迁移手册](https://github.com/yeying-community/marketplace/blob/main/skills/yeying-deployer/references/server-runbook.md) 停用旧任务、备份配置和状态，验证新入口后再切换定时任务。通用飞书通知脚本仍可选用。

## 目录说明

### `common/`

规划为公共函数、可复用脚本放在该目录下。

### `upgrade/`

提供统一的 `upgrade.sh`、静态制品部署器和升级配置。项目定制升级逻辑不放在本目录；
纳入统一升级流程的模块必须在安装包中提供 `scripts/upgrade.sh`，由统一入口按标准钩子调用。

### `package/`

提供 `compile_packages.sh`、自动打包、manifest 校验、WebDAV 制品传输和打包配置；
运行说明见该目录 README。升级入口会调用这里的传输脚本和 manifest 校验器。

### `monitor/`

服务监控的相关脚本统一放在该目录下。

### `change-log/`

版本变更说明相关脚本统一放在该目录下。

### `dingtalk-notify/`

钉钉通知相关的脚本统一放在该目录下。

### `feishu-notify/`

飞书通知相关的脚本统一放在该目录下。

### `backup-config/`

配置文件备份相关的脚本统一放在该目录下。

### `backup-database/`

数据库备份相关的脚本统一放在该目录下。

## 通用约定

- 运行前先阅读对应子目录 README，并从 `.env.template`、`*.template` 创建本地配置；模板文件名以目录实际内容为准。
- 凭据只保存在部署节点的未纳入 Git 的配置文件中，不写入脚本、示例或日志。
- 脚本默认将运行日志写入 `/opt/logs`；具体文件名以子目录 README 和脚本实现为准。通知脚本本身通常只写标准输出。
- 需要定时运行的脚本应使用 `flock` 避免并发执行，并在部署节点验证权限、路径和通知配置。
