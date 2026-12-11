<#
  install-game-mode-auto.ps1 — 让「自动游戏模式」监听器开机自启。

  两种安装方式，脚本自动挑能用的那种：
    1) 计划任务 Molly-GameModeAuto（动作走 wscript.exe + start-hidden.vbs，窗口从创建就是隐藏的）
    2) 计划任务被拒（权限不足/策略限制）→ 退到「启动文件夹里的 .lnk」，指向同一个 start-hidden.vbs

  路径全部按本文件所在目录推出来，仓库放哪都行。

  用法：
    install-game-mode-auto.cmd               # 安装（+ 立刻起一次）
    install-game-mode-auto.cmd -Uninstall    # 卸掉任务/快捷方式，并停掉正在跑的监听器
    powershell -File game-mode-auto.ps1 -Status
#>
[CmdletBinding()]
param([switch]$Uninstall)

$ErrorActionPreference = 'Stop'

$TASK_NAME = 'Molly-GameModeAuto'
$WSCRIPT   = Join-Path $env:SystemRoot 'System32\wscript.exe'
$WORKDIR   = $PSScriptRoot
$RUNNER    = Join-Path $WORKDIR 'start-hidden.vbs'
$PS1       = Join-Path $WORKDIR 'game-mode-auto.ps1'
$STARTUP   = [Environment]::GetFolderPath('Startup')
$LNK       = Join-Path $STARTUP 'Molly-GameModeAuto.lnk'

function Stop-Watcher {
  # 只杀「powershell -File game-mode-auto.ps1」那种（监听器本体）。
  # 别用宽泛的 CommandLine -match：外壳进程的命令行里也可能出现这个文件名，误杀会把自己打断。
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object {
      $_.ProcessId -ne $PID -and
      $_.CommandLine -match '-ExecutionPolicy\s+Bypass' -and
      $_.CommandLine -match 'game-mode-auto\.ps1' -and
      $_.CommandLine -notmatch 'install-game-mode-auto' -and
      $_.CommandLine -notmatch '-Command'
    } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

if ($Uninstall) {
  Stop-Watcher
  $t = Get-ScheduledTask -TaskName $TASK_NAME -ErrorAction SilentlyContinue
  if ($t) {
    Stop-ScheduledTask -TaskName $TASK_NAME -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TASK_NAME -Confirm:$false
    Write-Host "[OK] 已删计划任务：$TASK_NAME"
  }
  if (Test-Path $LNK) {
    Remove-Item -LiteralPath $LNK -Force
    Write-Host "[OK] 已删启动项：$LNK"
  }
  if (-not $t -and -not (Test-Path $LNK)) { Write-Host "[--] 本来就没装" }
  Write-Host "[OK] 监听器已停"
  return
}

foreach ($f in @($WSCRIPT, $RUNNER, $PS1)) {
  if (-not (Test-Path $f)) { throw "缺少文件：$f" }
}

# ---------- 1) 先试计划任务 ----------
$how = $null
try {
  $action = New-ScheduledTaskAction -Execute $WSCRIPT -Argument ('//nologo //B "' + $RUNNER + '"') -WorkingDirectory $WORKDIR
  $trigger = New-ScheduledTaskTrigger -AtLogOn
  $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit ([TimeSpan]::Zero)
  Register-ScheduledTask -TaskName $TASK_NAME -Action $action -Trigger $trigger -Settings $settings -RunLevel Limited -Force | Out-Null
  $how = 'task'
  Write-Host "[OK] 计划任务已注册：$TASK_NAME（登录时启动，走 start-hidden.vbs，不闪窗）"
} catch {
  Write-Host ('[--] 计划任务注册不上（' + $_.Exception.Message.Trim() + '），改用启动文件夹')
}

# ---------- 2) 退路：启动文件夹里的快捷方式 ----------
if ($how -ne 'task') {
  $ws = New-Object -ComObject WScript.Shell
  $sc = $ws.CreateShortcut($LNK)
  $sc.TargetPath = $WSCRIPT
  $sc.Arguments = '//nologo //B "' + $RUNNER + '"'
  $sc.WorkingDirectory = $WORKDIR
  $sc.WindowStyle = 7
  $sc.Description = 'Molly 自动游戏模式监听（隐藏窗口）'
  $sc.IconLocation = $WSCRIPT + ',0'
  $sc.Save()
  $how = 'startup'
  Write-Host "[OK] 启动项已创建：$LNK"
}

# ---------- 3) 立刻起一次 ----------
Stop-Watcher
Start-Sleep -Milliseconds 500
if ($how -eq 'task') { Start-ScheduledTask -TaskName $TASK_NAME }
else { Start-Process -FilePath $WSCRIPT -ArgumentList ('//nologo //B "' + $RUNNER + '"') -WindowStyle Hidden }
Start-Sleep -Seconds 4

$alive = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match 'game-mode-auto\.ps1' })
Write-Host ('[OK] 监听器进程数：' + $alive.Count)
if ($how -eq 'task') {
  $i = Get-ScheduledTaskInfo -TaskName $TASK_NAME
  Write-Host ('     任务状态=' + (Get-ScheduledTask -TaskName $TASK_NAME).State + '  上次结果=' + $i.LastTaskResult)
}
Write-Host ''
Write-Host '日常用法：'
Write-Host ('  看状态   powershell -NoProfile -ExecutionPolicy Bypass -File "' + $PS1 + '" -Status')
Write-Host ('  看命中   powershell -NoProfile -ExecutionPolicy Bypass -File "' + $PS1 + '" -SelfTest')
Write-Host '  卸载     install-game-mode-auto.cmd -Uninstall'
