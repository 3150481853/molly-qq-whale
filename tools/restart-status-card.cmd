@echo off
REM One-shot: restart DSH so lib/status-card.js + main.js 的状态卡片定时器生效
REM (spawned detached through restart-status-card-hidden.vbs -> explorer.exe)
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "${MOLLY_ROOT}\qq-whale\tools\restart-dsh-sanitize.ps1" -DelaySeconds 120 >> "${MOLLY_ROOT}\qq-whale\out\restart-status-card.log" 2>&1
if errorlevel 1 powershell.exe -NoProfile -ExecutionPolicy Bypass -File "${MOLLY_ROOT}\qq-whale\tools\restart-dsh-sanitize.ps1" -DelaySeconds 120 >> "${MOLLY_ROOT}\qq-whale\out\restart-status-card.log" 2>&1
