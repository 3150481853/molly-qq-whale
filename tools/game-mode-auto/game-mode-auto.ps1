<#
  game-mode-auto.ps1 — 检测到游戏进程时，自动把 Molly 的游戏模式打开；游戏退出后（宽限期到）自动关掉。

  为什么这样做：Molly 的游戏模式开关只有一个真源——data\qq-whale\game-mode.json。
  插件的 startGameModeSupervisor() 每 5 秒对一次盘，状态一变就自己 apply
  （关语音/点歌、关 watchdog 语音保活、停 SoVITS:9880 与嵌入 sidecar:8791）。
  所以外部只要**原子地**写这个文件就够了，不需要任何接口或权限。

  判定"在打游戏"用了两种信号，都不用维护大名单：
    1) 进程的 exe 落在已知游戏库根目录下（Steam/Epic/WeGame/Xbox...）——主流情况全中；
    2) config.json 的 exeWhitelist 里点名的进程名——给散装/绿色游戏兜底。

  用法：
    powershell -NoProfile -ExecutionPolicy Bypass -File game-mode-auto.ps1            # 常驻
    powershell ... -File game-mode-auto.ps1 -SelfTest                                  # 只看会命中谁，不动状态
    powershell ... -File game-mode-auto.ps1 -Status                                    # 看当前状态 + 任务 + 日志尾巴
    powershell ... -File game-mode-auto.ps1 -Simulate cs2.exe -ExitGraceSeconds 10     # 演练
#>
[CmdletBinding()]
param(
  [string]$ConfigPath,
  [switch]$SelfTest,
  [switch]$Status,
  [string]$Simulate = '',
  [int]$ExitGraceSeconds = -1,
  [int]$MaxSeconds = 0
)

$ErrorActionPreference = 'Continue'
$HERE = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ConfigPath) { $ConfigPath = Join-Path $HERE 'config.json' }

# 数据目录（必须和插件/控制台认的是同一个，否则写的状态没人看）。
# 顺序：环境变量 MOLLY_DATA_DIR → 仓库同级的 data\qq-whale（作者机布局）→ 插件默认 %USERPROFILE%\.dsh\qq-whale。
# 你的插件 dataDir 是自定义路径时，装之前先 setx MOLLY_DATA_DIR "<那个路径>"。
function Resolve-DataDir {
  $cands = New-Object System.Collections.ArrayList
  if ($env:MOLLY_DATA_DIR) { [void]$cands.Add([string]$env:MOLLY_DATA_DIR) }
  $repo = Split-Path (Split-Path $HERE -Parent) -Parent          # …\qq-whale
  if ($repo) { [void]$cands.Add((Join-Path (Split-Path $repo -Parent) 'data\qq-whale')) }
  if ($env:USERPROFILE) { [void]$cands.Add((Join-Path $env:USERPROFILE '.dsh\qq-whale')) }
  foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
  return @($cands)[0]
}

$DATA_DIR = Resolve-DataDir
$STATE_FILE = Join-Path $DATA_DIR 'game-mode.json'
$LOG_FILE = Join-Path $DATA_DIR 'game-mode-auto.log'
$TASK_NAME = 'Molly-GameModeAuto'

# ---------------- 配置 ----------------
$cfg = [ordered]@{
  pollSeconds        = 8
  exitGraceSeconds   = 90
  startConfirmSeconds = 0
  libraryRoots       = @()
  exeWhitelist       = @()
  exeBlacklist       = @()
  logMaxKB           = 512
  notify             = $true    # 进出游戏模式时在屏幕上弹提示条
  notifySeconds      = 2        # 提示条停留秒数
  notifyWhenOff      = $true    # 退出游戏时也弹
  notifyAllMonitors  = $true    # 每块屏幕都弹（关掉就只弹主屏）
}
if (Test-Path $ConfigPath) {
  try {
    $raw = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($k in @($cfg.Keys)) {
      if ($raw.PSObject.Properties.Name -contains $k) { $cfg[$k] = $raw.$k }
    }
  } catch {
    Write-Host ("[warn] config.json 读不动，用默认值: " + $_.Exception.Message)
  }
}
if ($ExitGraceSeconds -ge 0) { $cfg.exitGraceSeconds = $ExitGraceSeconds }
$cfg.libraryRoots = @($cfg.libraryRoots | ForEach-Object { (([string]$_).TrimEnd('\')).ToLower() } | Where-Object { $_ })
$cfg.exeWhitelist = @($cfg.exeWhitelist | ForEach-Object { ([string]$_).ToLower() } | Where-Object { $_ })
$cfg.exeBlacklist = @($cfg.exeBlacklist | ForEach-Object { ([string]$_).ToLower() } | Where-Object { $_ })

# ---------------- 日志 ----------------
function Rotate-Log {
  try {
    if (-not (Test-Path $LOG_FILE)) { return }
    $sizeKB = (Get-Item -LiteralPath $LOG_FILE).Length / 1KB
    if ($sizeKB -gt [double]$cfg.logMaxKB) {
      Move-Item -LiteralPath $LOG_FILE -Destination ($LOG_FILE + '.1') -Force
    }
  } catch {}
}
function Write-Log([string]$msg) {
  $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $msg
  try {
    Add-Content -LiteralPath $LOG_FILE -Value $line -Encoding UTF8
  } catch {}
  if (-not $Status) { Write-Host $line }
}

# ---------------- 状态文件（唯一真源） ----------------
function Read-State {
  try {
    if (-not (Test-Path $STATE_FILE)) { return $null }
    return (Get-Content -LiteralPath $STATE_FILE -Raw -Encoding UTF8 | ConvertFrom-Json)
  } catch { return $null }
}
function Write-State([bool]$on, [string]$why) {
  $ms = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $json = '{"on":' + $(if ($on) { 'true' } else { 'false' }) + ',"at":' + $ms + ',"auto":true,"why":"' + $why + '"}'
  $tmp = $STATE_FILE + '.tmp'
  try {
    [IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $STATE_FILE -Force
    $script:lastWrittenAt = [string]$ms    # 记下我们自己写的 at，用来区分「谁改的」
    return $true
  } catch {
    Write-Log ('[err] 写 game-mode.json 失败: ' + $_.Exception.Message)
    return $false
  }
}

# ---------------- 屏上提示（HUD 条） ----------------
function Show-Hint([bool]$on) {
  if (-not $cfg.notify) { return }
  if ((-not $on) -and (-not $cfg.notifyWhenOff)) { return }
  $ov = Join-Path $HERE 'overlay.ps1'
  if (-not (Test-Path -LiteralPath $ov)) { return }
  $kind = 'off'
  if ($on) { $kind = 'on' }
  $ovArgs = @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
    '-File', $ov, '-Kind', $kind, '-KeepSeconds', [string]$cfg.notifySeconds
  )
  if ($cfg.notifyAllMonitors) { $ovArgs += '-AllMonitors' }   # 每块屏都弹
  # 清掉跑太久还没自己退的 HUD（正常 3~5 秒就该没了），免得叠成一片
  try {
    $stale = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -match '-File\s+\S*overlay\.ps1' -and $_.CreationDate -lt (Get-Date).AddSeconds(-30) })
    foreach ($sp in $stale) { Stop-Process -Id $sp.ProcessId -Force -ErrorAction SilentlyContinue }
    if ($stale.Count) { Write-Log ('[warn] 清掉 ' + $stale.Count + ' 个卡住的提示条进程') }
  } catch {}
  try {
    Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList $ovArgs | Out-Null
  } catch {
    Write-Log ('[warn] 提示条没弹出来: ' + $_.Exception.Message)
  }
}

# ---------------- 盘上状态对账（自动写 / 手拨开关，两个来源都要认） ----------------
function Apply-StateHint([bool]$wantOn, [int]$sess) {
  $st = Read-State
  $curOn = $false
  $curAt = $null
  if ($st) {
    if ($st.on -eq $true) { $curOn = $true }
    if ($st.PSObject.Properties.Name -contains 'at') { $curAt = [string]$st.at }
  }
  # 起步时把盘上的现状当基线：启动前就存在的状态不算"有人手改"，不因此让位
  if ($null -eq $script:lastWrittenAt) { $script:lastWrittenAt = $curAt }
  if ($null -eq $script:lastSeenAt) { $script:lastSeenAt = $curAt }

  # at 变了 = 盘上的状态被改过（是我们写的，还是控制台/手改，靠 $external 区分）
  if ($curAt -ne $script:lastSeenAt) {
    $script:lastSeenAt = $curAt
    $mine = ($null -ne $curAt) -and ($curAt -eq [string]$script:lastWrittenAt)
    if (-not $mine) {
      if ($curOn -ne $wantOn -and $script:holdSession -ne $sess) {
        $script:holdSession = $sess
        Write-Log ('检测到外部改动（on=' + $curOn + '，at=' + $curAt + '），本轮让位不再自动拨，直到下次游戏进出')
      }
      # 手拨也要看得见：控制台里开关、或别的工具写盘，同样弹一次提示
      Write-Log ('外部改动（on=' + $curOn + '）→ 弹提示条')
      Show-Hint $curOn
    }
  }
  return [pscustomobject]@{ On = $curOn; At = $curAt }
}

# ---------------- 检测 ----------------
# 一趟 EnumWindows 拿到"有可见顶层窗口的进程"集合：
# 比逐个进程问 MainWindowHandle 快两个数量级（480 个进程从 ~1.2s 降到几毫秒）
if (-not ('WinSweep' -as [type])) {
  $cs = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class WinSweep {
  private delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
  [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
  [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
  [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
  public static int[] VisiblePids() {
    var set = new HashSet<int>();
    EnumWindows(delegate(IntPtr h, IntPtr l) {
      if (IsWindowVisible(h)) {
        uint pid;
        GetWindowThreadProcessId(h, out pid);
        if (pid != 0) set.Add((int)pid);
      }
      return true;
    }, IntPtr.Zero);
    int[] arr = new int[set.Count];
    set.CopyTo(arr);
    return arr;
  }
}
'@
  try { Add-Type -TypeDefinition $cs -Language CSharp | Out-Null } catch { }
}

function Get-RunningGames {
  $found = @()
  $procs = @()
  try { $procs = @(Get-Process -ErrorAction SilentlyContinue) } catch { return $found }
  $winPids = @{}
  try { foreach ($wid in [WinSweep]::VisiblePids()) { $winPids[[int]$wid] = $true } } catch { }
  foreach ($p in $procs) {
    $nm = ''
    try { $nm = $p.ProcessName } catch { continue }
    if (-not $nm) { continue }
    $exe = ($nm + '.exe').ToLower()
    if ($cfg.exeBlacklist -contains $exe) { continue }
    $hasWin = $false
    try { $hasWin = $winPids.ContainsKey([int]$p.Id) } catch { $hasWin = $false }
    if ($cfg.exeWhitelist -contains $exe) {
      $found += [pscustomobject]@{ Exe = $exe; Path = '(whitelist)'; Windowed = $true }
      continue
    }
    if ($cfg.libraryRoots.Count -eq 0) { continue }
    # 没窗口的后台进程一律不认（Select-GameHits 本来也只留有窗口的），
    # 顺手省掉对几百个系统进程逐个读 Path 的开销——整轮扫描从 ~5s 降到亚秒级
    if (-not $hasWin) { continue }
    $path = $null
    try { $path = $p.Path } catch { $path = $null }
    if ([string]::IsNullOrWhiteSpace($path)) { continue }
    $lp = $path.ToLower()
    foreach ($r in $cfg.libraryRoots) {
      if ($lp.StartsWith($r)) {
        # 库里跑的不一定是游戏（Wallpaper Engine、各种 launcher、工具），所以还要求它有主窗口
        $found += [pscustomobject]@{ Exe = $exe; Path = $path; Windowed = $hasWin }
        break
      }
    }
  }
  return $found
}
function Describe-Hits($hits, [int]$max = 4) {
  $hits = @($hits)
  $names = @($hits | Select-Object -First $max | ForEach-Object { $_.Exe })
  $s = ($names -join ', ')
  if ($hits.Count -gt $max) { $s += (' …共 ' + $hits.Count + ' 个') }
  return $s
}
# 候选里只认「有窗口的」和「白名单点名的」——库里常驻的后台件（Wallpaper Engine 之类）不算
function Select-GameHits($cand) {
  return @($cand | Where-Object { ($_.Windowed -eq $true) -or ($_.Path -eq '(whitelist)') -or ($_.Path -eq '(simulated)') })
}

# ---------------- 只读模式 ----------------
if ($Status) {
  $st = Read-State
  Write-Host '=== 当前游戏模式 ==='
  if ($st) { Write-Host ('  on=' + $st.on + '  at=' + $st.at + '  auto=' + $st.auto + '  why=' + $st.why) }
  else { Write-Host '  game-mode.json 不存在（= 关）' }
  Write-Host '=== 计划任务 ==='
  try {
    $t = Get-ScheduledTask -TaskName $TASK_NAME -ErrorAction Stop
    $i = Get-ScheduledTaskInfo -TaskName $TASK_NAME
    Write-Host ('  状态=' + $t.State + '  上次=' + $i.LastRunTime + '  上次结果=' + $i.LastTaskResult)
  } catch { Write-Host '  任务未安装' }
  Write-Host '=== 最近日志 ==='
  if (Test-Path $LOG_FILE) { Get-Content -LiteralPath $LOG_FILE -Tail 20 -Encoding UTF8 } else { Write-Host '  (无)' }
  return
}

if ($SelfTest) {
  $cand = @(Get-RunningGames)
  $hits = @(Select-GameHits $cand)
  Write-Host ('库根目录 ' + $cfg.libraryRoots.Count + ' 个，白名单 ' + $cfg.exeWhitelist.Count + ' 个，黑名单 ' + $cfg.exeBlacklist.Count + ' 个')
  Write-Host ('候选（落在库里/白名单的进程）: ' + $cand.Count + ' 个')
  foreach ($h in $cand) {
    $tag = '[后台]'
    if ($h.Windowed -eq $true) { $tag = '[有窗口]' }
    if ($h.Path -eq '(whitelist)') { $tag = '[白名单]' }
    Write-Host ('  ' + $tag + ' ' + $h.Exe + '   ' + $h.Path)
  }
  Write-Host ('判定为"在打游戏": ' + $hits.Count + ' 个')
  foreach ($h in $hits) { Write-Host ('  * ' + $h.Exe) }
  $st = Read-State
  if ($st) { Write-Host ('当前状态: on=' + $st.on) } else { Write-Host '当前状态: 无状态文件(=关)' }
  return
}

# ---------------- 常驻主循环 ----------------
$mutex = New-Object System.Threading.Mutex($false, 'Local\Molly-GameModeAuto')
$gotMutex = $false
try { $gotMutex = $mutex.WaitOne(0) } catch { $gotMutex = $false }
if (-not $gotMutex) {
  Write-Host '已有实例在跑，退出'
  return
}

Rotate-Log
$pollMs = [Math]::Max(2, [int]$cfg.pollSeconds) * 1000
$graceMs = [Math]::Max(0, [int]$cfg.exitGraceSeconds) * 1000
$confirmMs = [Math]::Max(0, [int]$cfg.startConfirmSeconds) * 1000
$startAt = Get-Date
Write-Log ('启动：每 ' + ($pollMs / 1000) + 's 探一次，游戏退出后 ' + ($graceMs / 1000) + 's 才关；库根 ' + $cfg.libraryRoots.Count + ' 个，白名单 ' + $cfg.exeWhitelist.Count + ' 个' + $(if ($Simulate) { '（演练模式：假装 ' + $Simulate + ' 在跑）' } else { '' }))

$session = 0
$lastRaw = $null
$lastSeen = [DateTime]::UtcNow
$seenSince = $null
$holdSession = -1
$desired = $false
$lastWrittenAt = $null      # 我们自己最后一次写入的 at（$null = 还没写过，见下面的"基线"逻辑）
$lastSeenAt = $null         # 上一轮看到的 at（用来判断"盘上的状态变了"，不管是谁改的）
$lastMtime = 0              # 上一眼看到的状态文件修改时间（快路径：手拨开关 1s 内就能反应过来）
try { $lastMtime = (Get-Item -LiteralPath $STATE_FILE -ErrorAction Stop).LastWriteTimeUtc.Ticks } catch {}

# 基线就在这里打：启动瞬间盘上的状态算"现状"，之后任何 at 变化都当外部改动处理
# （放在循环外，才不会把"启动后、第一轮扫描前"的手拨给吞掉）
$st0 = Read-State
if ($st0 -and ($st0.PSObject.Properties.Name -contains 'at')) {
  $lastSeenAt = [string]$st0.at
  $lastWrittenAt = $lastSeenAt
}

while ($true) {
  if ($MaxSeconds -gt 0 -and ((Get-Date) - $startAt).TotalSeconds -ge $MaxSeconds) {
    Write-Log '到达 -MaxSeconds，退出'
    break
  }

  if ($Simulate) {
    $hits = @([pscustomobject]@{ Exe = $Simulate.ToLower(); Path = '(simulated)'; Windowed = $true })
  } else {
    $hits = @(Select-GameHits (Get-RunningGames))
  }
  $isGame = ($hits.Count -gt 0)
  $now = [DateTime]::UtcNow

  if ($isGame) {
    $lastSeen = $now
    if ($null -eq $seenSince) { $seenSince = $now }
  } else {
    $seenSince = $null
  }

  if ($isGame -ne $lastRaw) {
    $session++
    if ($isGame) { Write-Log ('检测到游戏进程：' + (Describe-Hits $hits) + ' → 要开游戏模式') }
    else { Write-Log ('游戏进程都没了，等 ' + ($graceMs / 1000) + 's 宽限期') }
    $lastRaw = $isGame
  }

  $wantOn = $false
  if ($isGame) {
    if ($confirmMs -le 0 -or ($null -ne $seenSince -and ($now - $seenSince).TotalMilliseconds -ge $confirmMs)) { $wantOn = $true }
    else { $wantOn = $desired }
  } elseif (($now - $lastSeen).TotalMilliseconds -ge $graceMs) {
    $wantOn = $false
  } else {
    $wantOn = $desired
  }

  $state = Apply-StateHint $wantOn $session
  $curOn = [bool]$state.On
  $curAt = $state.At

  if ($holdSession -eq $session) {
    # 让位中：这次游戏进出期间听人的
  } elseif ($curOn -ne $wantOn) {
    $whyText = 'auto'
    if ($wantOn) { $whyText = 'game:' + (Describe-Hits $hits 2) } else { $whyText = 'game-exit' }
    if (Write-State $wantOn $whyText) {
      if ($wantOn) { Write-Log ('游戏模式 → 开（' + $whyText + '）') } else { Write-Log '游戏模式 → 关（游戏已退出）' }
      Show-Hint $wantOn
    }
  }

  $desired = $wantOn

  # 等下一轮：把 8s 切成 0.5s 小段，顺手盯一眼 game-mode.json 的修改时间。
  # 这样在控制台手拨开关，提示条 1s 内就弹，不用等下一轮进程扫描。
  $remain = $pollMs
  while ($remain -gt 0) {
    $slice = [Math]::Min(500, $remain)
    Start-Sleep -Milliseconds $slice
    $remain -= $slice
    $mt = $script:lastMtime
    try { $mt = (Get-Item -LiteralPath $STATE_FILE -ErrorAction Stop).LastWriteTimeUtc.Ticks } catch {}
    if ($mt -ne $script:lastMtime) {
      $script:lastMtime = $mt
      [void](Apply-StateHint $wantOn $session)
    }
  }
}

try { $mutex.ReleaseMutex() } catch {}
