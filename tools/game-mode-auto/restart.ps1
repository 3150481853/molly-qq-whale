<#
  restart.ps1 — 重启监听器（改了 config.json 之后用这个，让新配置生效）。

  用 wscript + start-hidden.vbs 起，所以不会有窗口闪一下。
  路径按本文件所在目录推出来，仓库放哪都行。
#>
$ErrorActionPreference = 'Continue'

$HERE    = $PSScriptRoot
$WSCRIPT = Join-Path $env:SystemRoot 'System32\wscript.exe'
$RUNNER  = Join-Path $HERE 'start-hidden.vbs'

function Resolve-DataDir {
  $cands = New-Object System.Collections.ArrayList
  if ($env:MOLLY_DATA_DIR) { [void]$cands.Add([string]$env:MOLLY_DATA_DIR) }
  $repo = Split-Path (Split-Path $HERE -Parent) -Parent
  if ($repo) { [void]$cands.Add((Join-Path (Split-Path $repo -Parent) 'data\qq-whale')) }
  if ($env:USERPROFILE) { [void]$cands.Add((Join-Path $env:USERPROFILE '.dsh\qq-whale')) }
  foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
  return @($cands)[0]
}

function Get-Watchers {
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object {
      $_.ProcessId -ne $PID -and
      $_.CommandLine -match '-ExecutionPolicy\s+Bypass' -and
      $_.CommandLine -match 'game-mode-auto\.ps1' -and
      $_.CommandLine -notmatch 'install-game-mode-auto' -and
      $_.CommandLine -notmatch '-Command'
    }
}

$old = @(Get-Watchers)
foreach ($p in $old) {
  Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
  Write-Host ('[--] 停掉旧实例 PID=' + $p.ProcessId)
}
if ($old.Count -gt 0) { Start-Sleep -Seconds 2 }

Start-Process -FilePath $WSCRIPT -ArgumentList ('//nologo //B "' + $RUNNER + '"') -WindowStyle Hidden
Start-Sleep -Seconds 6

$new = @(Get-Watchers)
Write-Host ('[OK] 当前实例数：' + $new.Count)
foreach ($p in $new) { Write-Host ('     PID=' + $p.ProcessId + '  起于 ' + $p.CreationDate) }
if ($new.Count -eq 0) { Write-Host '[X] 没起来，去看日志'; exit 1 }

$log = Join-Path (Resolve-DataDir) 'game-mode-auto.log'
if (Test-Path $log) {
  Write-Host '--- 日志尾 ---'
  Get-Content -LiteralPath $log -Tail 4 -Encoding UTF8
}
exit 0
