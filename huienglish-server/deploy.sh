#!/usr/bin/env bash
# 慧英语服务端 Docker 发布脚本
# 用法：./deploy.sh <init|package|image|login|push|up|release|all|logs|ps>
set -euo pipefail

cd "$(dirname "$0")"

COMPOSE_FILE="docker-compose.prod.yml"
JAR_SOURCE="huienglish-api/target/huienglish-api-1.0.0.jar"
APP_JAR="app.jar"
MVN="${MVN:-../tools/apache-maven-3.9.9/bin/mvn}"
BASE_IMAGE="${BASE_IMAGE:-docker.m.daocloud.io/library/eclipse-temurin:17-jre-jammy}"
ACR_USERNAME="${ACR_USERNAME:-huixinet}"

log()  { printf '\033[32m[deploy]\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[warn]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

load_env() {
  [ -f .env ] || die "缺少 .env，请先执行 ./deploy.sh init（或用 .env.example 复制并修改）"
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
  [ -n "${ACR_REGISTRY:-}" ] && [ -n "${ACR_NAMESPACE:-}" ] && [ -n "${ACR_REPO:-}" ] || die ".env 缺少 ACR_* 变量"
  IMAGE="${ACR_REGISTRY}/${ACR_NAMESPACE}/${ACR_REPO}:${IMAGE_TAG:-v1}"
  export IMAGE
}

require_docker() {
  command -v docker >/dev/null 2>&1 || die "未找到 docker（本机可在 ECS 上执行，或安装 Docker Desktop 后再发布）"
}

compose() {
  if docker compose version >/dev/null 2>&1; then
    docker compose -f "$COMPOSE_FILE" "$@"
  elif command -v docker-compose >/dev/null 2>&1; then
    docker-compose -f "$COMPOSE_FILE" "$@"
  else
    die "未找到 docker compose 插件或 docker-compose 命令"
  fi
}

random_secret() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand "$@"
  else
    die "未找到 openssl，无法生成随机密钥"
  fi
}

cmd_init() {
  mkdir -p secrets logs
  if [ ! -f .env ]; then
    local redis_pw crypto_secret admin_token
    redis_pw="$(random_secret -hex 16)"
    crypto_secret="$(random_secret -base64 32 | tr -d '\n')"
    admin_token="$(random_secret -hex 24)"
    sed \
      -e "s|__REDIS_PASSWORD__|${redis_pw}|g" \
      -e "s|__APP_CRYPTO_SECRET__|${crypto_secret}|g" \
      -e "s|__APP_ADMIN_TOKEN__|${admin_token}|g" \
      .env.example > .env
    chmod 600 .env
    log "已生成 .env（含随机 REDIS_PASSWORD / APP_CRYPTO_SECRET / APP_ADMIN_TOKEN）"
  else
    log ".env 已存在，保持不变"
  fi
  if [ ! -f secrets/jwt_private.pem ] || [ ! -f secrets/jwt_public.pem ]; then
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out secrets/jwt_private.pem
    openssl pkey -in secrets/jwt_private.pem -pubout -out secrets/jwt_public.pem
    chmod 600 secrets/jwt_private.pem
    chmod 644 secrets/jwt_public.pem
    log "已生成 JWT RSA 密钥：secrets/jwt_private.pem / secrets/jwt_public.pem"
  else
    log "JWT RSA 密钥已存在，保持不变"
  fi
}

cmd_package() {
  [ -x "$MVN" ] || MVN="mvn"
  command -v "$MVN" >/dev/null 2>&1 || die "未找到 Maven（可设置环境变量 MVN=/path/to/mvn）"
  log "Maven 打包（跳过测试）..."
  "$MVN" -B -q -DskipTests package
  [ -f "$JAR_SOURCE" ] || die "打包完成但未找到 $JAR_SOURCE"
  cp -f "$JAR_SOURCE" "$APP_JAR"
  log "已生成 $APP_JAR（$(du -h "$APP_JAR" | cut -f1)）"
}

cmd_image() {
  require_docker
  [ -f "$APP_JAR" ] || die "缺少 $APP_JAR：本地请先执行 ./deploy.sh package；ECS 上请上传 app.jar"
  load_env
  log "构建镜像 ${IMAGE}（BASE_IMAGE=${BASE_IMAGE}）..."
  docker build --platform linux/amd64 --build-arg "BASE_IMAGE=${BASE_IMAGE}" -t "$IMAGE" .
  log "镜像构建完成：${IMAGE}"
}

cmd_login() {
  require_docker
  load_env
  local docker_config="${DOCKER_CONFIG:-$HOME/.docker}/config.json"
  if [ -n "${ACR_PASSWORD:-}" ]; then
    printf '%s' "$ACR_PASSWORD" | docker login "$ACR_REGISTRY" --username "$ACR_USERNAME" --password-stdin
  elif [ -f "$docker_config" ] && grep -q "\"${ACR_REGISTRY}\"" "$docker_config"; then
    log "检测到已保存的 ACR 登录凭据（${ACR_REGISTRY}），跳过登录"
  else
    log "登录 ACR：${ACR_REGISTRY}（用户名=${ACR_USERNAME}），按提示输入仓库登录密码..."
    docker login "$ACR_REGISTRY" --username "$ACR_USERNAME"
  fi
}

cmd_push() {
  require_docker
  load_env
  docker image inspect "$IMAGE" >/dev/null 2>&1 || die "本地不存在镜像 ${IMAGE}，请先执行 ./deploy.sh image"
  log "推送镜像 ${IMAGE} ..."
  docker push "$IMAGE"
}

check_manual_redis() {
  require_docker
  local existing
  existing="$(docker ps -aq -f "name=^huienglish-redis$" || true)"
  if [ -n "$existing" ]; then
    local project
    project="$(docker inspect "$existing" --format '{{index .Config.Labels "com.docker.compose.project"}}' 2>/dev/null || true)"
    if [ -z "$project" ]; then
      warn "检测到手工创建的 huienglish-redis 容器（非 Compose 管理）。"
      warn "为避免端口/容器名冲突，如其中无重要数据，请先执行：docker rm -f huienglish-redis"
      die "请先移除旧 redis 容器后重试"
    fi
  fi
}

cmd_up() {
  require_docker
  load_env
  check_manual_redis
  compose up -d --remove-orphans
  log "服务已启动："
  compose ps
  log "健康检查：curl -fsS http://127.0.0.1:${HOST_PORT:-8601}/api/v1/health"
}

cmd_release() {
  load_env
  [ -f "$APP_JAR" ] || die "缺少 $APP_JAR：请先在本地执行 ./deploy.sh package 并上传 app.jar 到本目录"
  cmd_image
  cmd_login
  cmd_push
  cmd_up
}

cmd_all() {
  load_env
  cmd_package
  cmd_image
  cmd_login
  cmd_push
  log "本地打包推送完成；请到 ECS 上执行 ./deploy.sh up 启动/更新"
}

cmd_logs() { require_docker; load_env; compose logs -f --tail=100 app; }
cmd_ps()   { require_docker; load_env; compose ps; }

case "${1:-}" in
  init)    cmd_init ;;
  package) cmd_package ;;
  image)   cmd_image ;;
  login)   cmd_login ;;
  push)    cmd_push ;;
  up)      cmd_up ;;
  release) cmd_release ;;
  all)     cmd_all ;;
  logs)    cmd_logs ;;
  ps)      cmd_ps ;;
  *)
    cat <<'EOF'
用法：./deploy.sh <command>

  init       生成 .env（随机安全密钥）与 JWT RSA 密钥（已有则保留）
  package    本地 Maven 打包并复制为 app.jar（需要 JDK 17 + Maven）
  image      用 app.jar 构建 linux/amd64 镜像并打 ACR 标签
  login      登录阿里云 ACR（交互输入密码，或设置 ACR_PASSWORD 环境变量）
  push       推送镜像到 ACR
  up         启动/更新 app + redis（docker compose）
  release    ECS 一键发布：image -> login -> push -> up（需先有 app.jar）
  all        本地一键：package -> image -> login -> push
  logs       查看 app 实时日志
  ps         查看服务状态
EOF
    exit 1
    ;;
esac
