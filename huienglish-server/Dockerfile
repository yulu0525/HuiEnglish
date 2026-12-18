# 慧英语服务端运行镜像（构建前请在 huienglish-server 根目录执行 ./deploy.sh package 生成 app.jar）
# 默认使用国内可访问的 DaoCloud 镜像源；如服务器有 Docker Hub 加速可覆盖：
#   docker build --build-arg BASE_IMAGE=eclipse-temurin:17-jre-jammy -t ...
ARG BASE_IMAGE=docker.m.daocloud.io/library/eclipse-temurin:17-jre-jammy
FROM ${BASE_IMAGE}

ENV TZ=UTC \
    LANG=C.UTF-8 \
    JAVA_OPTS="-Xms256m -Xmx768m -Duser.timezone=UTC -Dfile.encoding=UTF-8"

WORKDIR /app

# 以固定 UID 运行，避免容器内 root；/app/logs 可用于挂载日志目录
RUN mkdir -p /app/logs && chown -R 10001:0 /app

COPY --chown=10001:0 app.jar /app/app.jar

USER 10001:0
EXPOSE 8080

ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar /app/app.jar"]
