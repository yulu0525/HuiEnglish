# 慧英语服务端部署说明（阿里云 ACR + ECS Docker）

## 1. 部署架构

```text
本地构建 app.jar
   │  scp 上传 /home/huienglish（Dockerfile、compose、.env、secrets、app.jar）
   ▼
ECS 构建 linux/amd64 镜像
   ▼  docker push
阿里云 ACR：registry.cn-zhangjiakou.aliyuncs.com/huienglish/huienglish-server:v1
   ▼  docker compose pull / up（ECS）
huienglish-server 容器（内部 8080，宿主机 8601）
   └── Redis 容器（compose 内网，带密码 + AOF 持久卷，仅 127.0.0.1:6379 可调试）
```

- 对外地址：`http://english.huixinet.com:8601`（ECS 安全组需放行 TCP **8601**）
- **部署目录固定为 `/home/huienglish`**：ECS 上的 Docker 是 Snap 版（`snap list docker` 可见，`docker info` 显示 Ubuntu Core），Snap 沙箱无法挂载 `/opt`，放 `/opt/huienglish` 会报 `bind source path does not exist`；`/home` 下可正常 bind mount。
- 本机 SSH 使用密钥 `~/.ssh/aliyun_mchioc_rsa`（ECS 仅允许公钥登录）：`ssh -i ~/.ssh/aliyun_mchioc_rsa root@47.92.96.174`，`scp` 同样加 `-i`。
- `secrets/jwt_*.pem` 需保持 **644**（容器内以 UID 10001 读取，若为 600 会报 `/run/secrets/jwt_private AccessDeniedException`）；目录 `secrets/` 设为 700 即可。
- Redis 卷提示 `volume "huienglish_redis_data" already exists but was not created by Docker Compose` 只是警告，可忽略。
- 数据库：沿用当前阿里云 RDS `hx_english`（需把 ECS 公网/内网 IP 加入 RDS 白名单；Flyway 启动自动校验 V1–V10）
- 原有手工启动的 `huienglish-redis` 容器（无密码、0.0.0.0 暴露）会被 compose 管理的新 Redis 替代，首次部署前需移除。

## 2. 首次部署

### 2.1 本地准备（已生成过可跳过）

```bash
cd huienglish-server

# 生成 .env（随机敏感密钥）与 JWT RSA 密钥（secrets/，已被 .gitignore 忽略）
./deploy.sh init

# 打包并复制为 app.jar（需 JDK 17 + Maven）
./deploy.sh package
```

> 已在本机执行过 `init` 和 `package`，当前 `huienglish-server/.env`、`secrets/`、`app.jar` 已就绪。
> 请勿把 `.env`、`secrets/`、`app.jar` 提交到仓库（已被忽略）。

### 2.2 上传到 ECS

```bash
# 本机使用阿里云私钥登录；ECS IP 以实际为准（域名当前解析为 47.92.96.174）
ssh -i ~/.ssh/aliyun_mchioc_rsa root@47.92.96.174 "mkdir -p /home/huienglish"

scp -i ~/.ssh/aliyun_mchioc_rsa Dockerfile .dockerignore docker-compose.prod.yml deploy.sh .env .env.example app.jar \
  root@47.92.96.174:/home/huienglish/
scp -i ~/.ssh/aliyun_mchioc_rsa -r secrets root@47.92.96.174:/home/huienglish/
```

### 2.3 ECS 上构建镜像、推送 ACR 并启动

```bash
ssh root@47.92.96.174
cd /home/huienglish
chmod 600 .env

# 如之前手工创建过 huienglish-redis，先移除（确认其中无重要数据）
docker rm -f huienglish-redis || true

chmod +x deploy.sh

# 构建 linux/amd64 镜像 → 登录 ACR（按提示输入仓库登录密码）→ 推送 → 启动
./deploy.sh release
```

说明：
- 登录用户名为 `huixinet`，域名 `registry.cn-zhangjiakou.aliyuncs.com`；仓库 `huienglish/huienglish-server`，标签 `v1`。
- 非交互环境也可以用：`ACR_PASSWORD=xxx ./deploy.sh release`（密码会经 stdin 传给 docker login）。
- `release` 第一步构建镜像会拉取基础镜像 `docker.m.daocloud.io/library/eclipse-temurin:17-jre-jammy`；若服务器网络不通可换源：
  ```bash
  BASE_IMAGE=eclipse-temurin:17-jre-jammy ./deploy.sh image
  ```
- 首次 `docker build` 需要几分钟。

### 2.4 验证

```bash
cd /home/huienglish
docker compose -f docker-compose.prod.yml ps
curl -fsS http://127.0.0.1:8601/api/v1/health
docker compose -f docker-compose.prod.yml logs -f --tail=100 app
```

外部验证（需 ECS 安全组入方向放行 TCP 8601，且服务器防火墙放行）：

```bash
curl -fsS http://english.huixinet.com:8601/api/v1/health
```

## 3. 首次启动后的必要处理

1. **重新录入 AI 模型 Key**：`.env` 中生成了新的 `APP_CRYPTO_SECRET`，旧密钥加密的 `hx_ai_provider.key_cipher` 无法解密，需要走后台接口重录：
   ```bash
   cd /home/huienglish
   TOKEN=$(grep '^APP_ADMIN_TOKEN=' .env | cut -d= -f2-)
   curl -s http://127.0.0.1:8601/api/v1/admin/ai/providers -H "X-Admin-Token: $TOKEN"
   # 假设 TokenHub 是 id=2，替换 apiKey 为真实 Key
   curl -s -X PATCH http://127.0.0.1:8601/api/v1/admin/ai/providers/2 \
     -H "Content-Type: application/json" -H "X-Admin-Token: $TOKEN" \
     -d '{"apiKey":"<TokenHub API Key>"}'
   curl -s -X POST http://127.0.0.1:8601/api/v1/admin/ai/providers/2/test \
     -H "X-Admin-Token: $TOKEN"
   ```
   如果此前已插入了 id=3 的 TokenHub 记录，把上面 id 换成 3，并确认它是默认（`is_default=1`）。
2. **重新登录**：部署使用固定的新 JWT RSA 密钥，旧的登录 token 全部失效，App 重新登录即可（重启/重建容器不会再失效）。
3. **客户端 API 地址**：客户端里配置的 API 地址需指向 `http://english.huixinet.com:8601`（当前为明文 HTTP；正式发布鸿蒙包若要求 HTTPS，需要在 ECS 前置 Caddy/Nginx + 证书）。
4. **检查旧 Redis 数据**：如旧 `huienglish-redis` 里有需要保留的数据（一般没有），请先备份再删除；新 Redis 数据保存在 Docker 卷 `huienglish_redis_data`。

## 4. 后续发布

**推荐：本机 PowerShell 一键发布 `release.ps1`**（已实测通过）

```powershell
cd D:\ITCode\Github\Harmony\HuiEnglish\huienglish-server
.\release.ps1                # 打包 → 上传 app.jar → ECS 构建镜像/推 ACR/更新容器 → 健康检查
```

流程：本地 `mvn package` 生成 `app.jar` → `scp` 到 `root@47.92.96.174:/home/huienglish/app.jar` → SSH 在 ECS 执行 `./deploy.sh release`（Docker 构建镜像 → 跳过已保存的 ACR 登录 → push v1 → `docker compose up -d`）→ 轮询 `127.0.0.1:8601/api/v1/health`，200 则成功，否则自动打印最近 60 行日志。

常用参数：
- `.\release.ps1 -SkipBuild`：跳过本地 Maven 打包，直接用现有 `app.jar` 发布
- `.\release.ps1 -SyncConfig`：同时上传更新后的 `Dockerfile / .dockerignore / docker-compose.prod.yml / deploy.sh / .env.example`（**不会覆盖**服务器上的 `.env` 与 `secrets/`）
- 修改 SSH 密钥/服务器/端口：`-KeyPath`、`-Remote`、`-RemoteDir`、`-HostPort`

**手工等价命令（Git Bash）**
```bash
# 本地：重新打包
cd huienglish-server
./deploy.sh package
scp -i ~/.ssh/aliyun_mchioc_rsa app.jar root@47.92.96.174:/home/huienglish/app.jar

# ECS：重新构建、推送、滚动重建 app（不重启 redis）
ssh -i ~/.ssh/aliyun_mchioc_rsa root@47.92.96.174 \
  "cd /home/huienglish && ./deploy.sh release"
```

说明：`deploy.sh` 会检查本机已保存的 ACR 登录凭据，存在时自动跳过 `docker login`；若凭据失效或更换服务器，先执行 `docker login --username=huixinet registry.cn-zhangjiakou.aliyuncs.com`，或用 `ACR_PASSWORD=xxx ./deploy.sh release` 非交互登录。首次/切换环境时先确保 ECS 上 `chmod 644 secrets/jwt_*.pem`、`chmod 700 secrets`。

需要多版本/回滚时：修改 `.env` 中 `IMAGE_TAG=v2`（同时上传 `.env` 或直接在 ECS 改），每次递增；回滚时把 `IMAGE_TAG` 改回旧版本并执行：

```bash
docker compose -f docker-compose.prod.yml up -d
```

## 5. 常用命令

```bash
./deploy.sh ps      # 查看容器状态
./deploy.sh logs    # 查看 app 日志
./deploy.sh up      # 仅启动/更新（不构建推送）
./deploy.sh image   # 仅构建镜像（需要 app.jar）
./deploy.sh push    # 仅推送镜像（需先 image 且已 login）
./deploy.sh login   # 单独登录 ACR
```

## 6. 可选：把数据库等敏感配置改走环境变量

当前不配置也沿用 `application.yml` 内默认 RDS、华为登录等配置，方便快速上线；正式环境建议把 `.env.example` 中注释的 `DB_*`、`HUAWEI_*` 等取消注释并填值，尤其替换 `application.yml` 里的明文密码/Client Secret，然后：

```bash
docker compose -f docker-compose.prod.yml up -d --force-recreate app
```

## 7. 安全提醒

- `.env`、`secrets/jwt_private.pem` 只留在服务器和本机，不要提交仓库、不要发聊天/邮件。
- `APP_CRYPTO_SECRET` 一旦更换，数据库里已加密的模型 Key 会全部失效需重新录入；`APP_ADMIN_TOKEN` 用于后台接口，请妥善保管。
- Redis 已设置密码且仅绑定 `127.0.0.1:6379`；ECS 安全组无需放行 6379。
- 管理后台接口（`/api/v1/admin/**`）当前通过公网 8601 也可访问，仅靠 `X-Admin-Token` 保护；上线后建议安全组限制来源或改用 HTTPS/内网访问。
- 当前 8601 为明文 HTTP，存在被窃听风险；正式对公网开放建议尽快配置 HTTPS 域名（Caddy 自动证书或 Nginx + 云盾证书）。
