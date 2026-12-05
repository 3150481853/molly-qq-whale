# ============================================================
# restart-dsh-sanitize.ps1 —— 出站清洗补丁（persona-sanitize ⑥ / persona.js 回执护栏）生效用
#
# 为什么单独写一个：补丁改的是插件 lib 里的 ES 模块，DSH 主进程已经把旧代码
# 加载进内存了，不重启就不生效。而"重启 DSH"这件事必须在 DSH 进程**之外**
# 执行（否则杀掉自己就没人把它拉起来了），所以由调用方用
# Win32_Process.Create 以脱离父子树的方式拉起本脚本。
#
# 2026-11-19 场景：Molly 把 bili 的压缩失败回执（[ACP] Compression FAILED…）
# 当正文发进了 QQ 群 125。修法见 lib/persona-sanitize.js:82-89 与 lib/persona.js:214。
#
# 行为：
#   1. 等 DelaySeconds（让上一个 turn 的回复先送达用户）
#   2. start-dsh.ps1 -Force（先结束所有 DSH 进程，再用 explorer 拉起，避免提权）
#   3. 等 DSH 的 1084 端口回来
#   4. 等 OneBot 3001 回来（SnowLuma 是 DSH 的子进程，会跟着死）；
#      90 秒还没回来就跑 snowluma-start.ps1 兜底
#   5. 全程写日志：<qq-whale>\out\restart-sanitize.log
# ============================================================

param(
  [int]$DelaySeconds = 25,
  [int]$DshWaitSeconds = 90,
  [int]$OneBotWaitSeconds = 120
)

$ErrorActionPreference = 'Continue'

$TOOLS  = $PSScriptRoot
$ROOT   = Split-Path -Parent $TOOLS
$OUT    = Join-Path $ROOT 'out'
$LOG    = Join-Path $OUT 'restart-sanitize.log'

if (-not (Test-Path $OUT)) { New-Item -ItemType Directory -Path $OUT -Force | Out-Null }

function Log([string]$msg) {
  $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
  try { Add-Content -Path $LOG -Value $line -Encoding UTF8 } catch { }
}

function Test-Port([int]$port) {
  try {
    $c = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction Stop
    return (@($c).Count -gt 0)
  } catch { return $false }
}

Log "=== 开始：出站清洗补丁生效重启（延迟 ${DelaySeconds}s）==="
Start-Sleep -Seconds $DelaySeconds

# 1) 重启 DSH（start-dsh.ps1 -Force 内部会先 Stop-Process 再拉起）
Log '调用 start-dsh.ps1 -Force'
try {
  & (Join-Path $TOOLS 'start-dsh.ps1') -Force 2>&1 | ForEach-Object { Log ('  ' + $_) }
  Log 'start-dsh.ps1 返回'
} catch {
  Log ('start-dsh.ps1 抛错：' + $_.Exception.Message)
}

# 2) 等 DSH 主进程重新起来（不认固定端口：GUI 端口每次重启都会变，1084→12239 这种）
$restartAt = (Get-Date).AddSeconds(-3)
$deadline = (Get-Date).AddSeconds($DshWaitSeconds)
$dshOk = $false
while ((Get-Date) -lt $deadline) {
  $new = Get-CimInstance Win32_Process -Filter "Name='DeepSeek Harness.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CreationDate -gt $restartAt }
  if (@($new).Count -gt 0) { $dshOk = $true; break }
  Start-Sleep -Seconds 2
}
Log ('DSH 主进程重生 : ' + $(if ($dshOk) { 'OK' } else { 'TIMEOUT' }))

# 3) 等 OneBot 回来（SnowLuma 跟着 DSH 死了，插件一般会自己拉起来）
$deadline = (Get-Date).AddSeconds($OneBotWaitSeconds)
$onebotOk = $false
while ((Get-Date) -lt $deadline) {
  if (Test-Port 3001) { $onebotOk = $true; break }
  Start-Sleep -Seconds 3
}

if (-not $onebotOk) {
  Log 'OneBot 3001 没回来，跑 snowluma-start.ps1 兜底'
  try {
    & (Join-Path $TOOLS 'snowluma-start.ps1') 2>&1 | ForEach-Object { Log ('  ' + $_) }
  } catch {
    Log ('snowluma-start.ps1 抛错：' + $_.Exception.Message)
  }
  Start-Sleep -Seconds 10
  $onebotOk = Test-Port 3001
}
Log ('OneBot 3001 : ' + $(if ($onebotOk) { 'OK' } else { 'TIMEOUT —— 需要手动 snowluma-start.ps1' }))

Log '=== 结束 ==='