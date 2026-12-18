# Weaviate

本目录通过 Docker Compose 在目标机运行 Weaviate。Compose 文件固定使用 Weaviate `1.32.5`，默认只向本机发布 HTTP `18083` 与 gRPC `50051`。HTTP 宿主机端口 `18083` 映射到容器内部 `8080`，Knowledge 可通过 `127.0.0.1:18083` 访问。匿名访问仅在本机开放，避免把无鉴权的 Weaviate API 暴露到公网。

## 首次启动

目标机需要安装并启动 Docker Engine 与 Docker Compose 插件。以生产机 `/root/code/deployer` 检出目录为例：

```bash
cd /root/code/deployer/middleware/weaviate
docker compose config --quiet
install -d -m 0750 /opt/deploy/weaviate/data
docker compose pull weaviate
docker compose up -d --wait
```

Compose 默认把数据保存在 `/opt/deploy/weaviate/data`，升级或重新创建容器时会保留数据。其他主机可以通过 `WEAVIATE_DATA_PATH` 指定持久化目录，启动和后续 Compose 命令都应使用相同的值。

```bash
export WEAVIATE_DATA_PATH=/srv/knowledge/weaviate
install -d -m 0750 "$WEAVIATE_DATA_PATH"
docker compose up -d --wait
```

不要对现有 Weaviate 数据目录运行 `docker compose down -v` 或手动删除。启动前确认该目录位于空间充足的持久化文件系统，并持续监控磁盘使用量。

## 检查与维护

Compose 的健康检查请求 Weaviate readiness 接口。也可以从目标机运行：

```bash
docker compose ps
curl --fail http://127.0.0.1:18083/v1/.well-known/ready
curl --fail http://127.0.0.1:18083/v1/meta
curl --fail http://127.0.0.1:18083/v1/nodes
docker compose logs --tail=100 weaviate
```

停止服务但保留数据：

```bash
docker compose stop
docker compose start
```

更新镜像时先检查版本变更说明，再修改 `docker-compose.yml` 中的固定版本，随后执行 `docker compose pull weaviate` 和 `docker compose up -d --wait`。回滚时恢复之前的镜像版本。不要将版本改成 `latest`。

备份前先停止容器，再归档持久化目录，避免复制过程中数据库文件变化：

```bash
data_path="${WEAVIATE_DATA_PATH:-/opt/deploy/weaviate/data}"
docker compose stop
tar -czf "/opt/deploy/weaviate-backup-$(date +%Y%m%d%H%M%S).tar.gz" \
  -C "$(dirname "$data_path")" "$(basename "$data_path")"
docker compose start
```

将备份文件复制到独立存储并定期演练恢复。该服务是 Knowledge 向量索引加速层，PostgreSQL 仍是业务数据来源。Weaviate 数据丢失后可以按 Knowledge《向量索引运维手册》从 PostgreSQL 重建索引。

## Knowledge 接入

Weaviate 启动和健康检查通过后，再在 Knowledge 的生产配置中设置：

```dotenv
VECTOR_STORE_MODE=weaviate
WEAVIATE_URL=http://127.0.0.1:18083
WEAVIATE_HOST=127.0.0.1
WEAVIATE_PORT=18083
WEAVIATE_GRPC_PORT=50051
WEAVIATE_API_KEY=
```

Knowledge 与 Weaviate 在同一台主机运行时使用以上地址。若 Knowledge 移到其他主机，需要调整绑定地址、防火墙和认证配置，不能直接把匿名端口暴露到公网。`EMBEDDING_DIMENSIONS` 必须与实际 embedding 模型一致。切换到 Weaviate 后，按 Knowledge《向量索引运维手册》对现有知识库执行首次重建索引，再检查 Knowledge 的存储健康状态与检索结果。
