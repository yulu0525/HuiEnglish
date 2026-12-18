# 慧英语服务端一键发布（本机 PowerShell）
# 用法：
#   .\release.ps1                # 本地打包 -> 上传 app.jar -> ECS 构建镜像/推 ACR/更新容器 -> 健康检查
#   .\release.ps1 -SkipBuild     # 跳过本地 Maven，直接用现有 app.jar 发布
#   .\release.ps1 -SyncConfig    # 同时上传 Dockerfile / compose / deploy.sh / .env.example（不覆盖 .env 与 secrets）
param(
    [string]$KeyPath = "$HOME\.ssh\aliyun_mchioc_rsa",
    [string]$Remote = "root@47.92.96.174",
    [string]$RemoteDir = "/home/huienglish",
    [int]$HostPort = 8601,
    [switch]$SkipBuild,
    [switch]$SyncConfig
)

$ErrorActionPreference = "Stop"
Set-Location -LiteralPath $PSScriptRoot

if (-not (Test-Path -LiteralPath $KeyPath)) {
    throw "SSH 密钥不存在：$KeyPath"
}

function Log([string]$msg) {
    Write-Host "[release] $msg" -ForegroundColor Green
}

$SshArgs = @("-i", $KeyPath, "-o", "BatchMode=yes", "-o", "ConnectTimeout=10")

# 1. 本地打包
if (-not $SkipBuild) {
    $mvn = Join-Path $PSScriptRoot "..\tools\apache-maven-3.9.9\bin\mvn.cmd"
    if (-not (Test-Path -LiteralPath $mvn)) {
        throw "找不到 Maven：$mvn"
    }
    Log "1/4 本地 Maven 打包"
    & $mvn -B -q -DskipTests package
    if ($LASTEXITCODE -ne 0) { throw "Maven 打包失败" }
    Copy-Item -Force -LiteralPath "huienglish-api\target\huienglish-api-1.0.0.jar" -Destination "app.jar"
    $size = [math]::Round((Get-Item -LiteralPath "app.jar").Length / 1MB, 1)
    Log "app.jar 已更新（${size} MB）"
} else {
    Log "跳过打包（-SkipBuild）"
}

if (-not (Test-Path -LiteralPath "app.jar")) {
    throw "缺少 app.jar，请先不加 -SkipBuild 执行一次"
}

# 2. 上传 app.jar
Log "2/4 上传 app.jar 到 ${Remote}:${RemoteDir}"
& scp @SshArgs app.jar "${Remote}:${RemoteDir}/app.jar"
if ($LASTEXITCODE -ne 0) { throw "scp 上传 app.jar 失败" }

# 可选：同步部署配置
if ($SyncConfig) {
    Log "同步部署配置（不会覆盖服务器上的 .env 与 secrets）"
    & scp @SshArgs Dockerfile .dockerignore docker-compose.prod.yml deploy.sh .env.example "${Remote}:${RemoteDir}/"
    if ($LASTEXITCODE -ne 0) { throw "scp 上传部署配置失败" }
}

# 3. ECS 上构建镜像 -> 推 ACR -> 更新容器
Log "3/4 ECS 构建镜像、推送 ACR 并更新容器"
$remoteCmd = "set -euo pipefail; cd $RemoteDir; chmod 644 secrets/jwt_private.pem secrets/jwt_public.pem 2>/dev/null || true; chmod +x deploy.sh; ./deploy.sh release"
& ssh @SshArgs $Remote $remoteCmd
if ($LASTEXITCODE -ne 0) {
    throw "ECS 发布失败；排查日志：ssh $($SshArgs -join ' ') $Remote `"cd $RemoteDir && ./deploy.sh logs`""
}

# 4. 健康检查（最多等待 60 秒）
Log "4/4 健康检查 http://127.0.0.1:${HostPort}/api/v1/health"
$ok = $false
for ($i = 1; $i -le 30; $i++) {
    $code = & ssh @SshArgs $Remote "curl -s -m 3 -o /dev/null -w '%{http_code}' http://127.0.0.1:${HostPort}/api/v1/health" 2>$null
    if ($null -ne $code -and $code.ToString().Trim() -eq "200") {
        $ok = $true
        break
    }
    Start-Sleep -Seconds 2
}

if ($ok) {
    Log "发布成功：健康检查返回 200"
    & ssh @SshArgs $Remote "docker ps --filter name=huienglish- --format '{{.Names}} {{.Status}}'"
} else {
    Write-Host "健康检查未通过，最近日志：" -ForegroundColor Red
    & ssh @SshArgs $Remote "cd $RemoteDir && docker compose -f docker-compose.prod.yml logs --tail=60 app"
    exit 1
}
