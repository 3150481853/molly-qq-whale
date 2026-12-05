@echo off
echo started %DATE% %TIME% >> "${MOLLY_ROOT}\qq-whale\out\restart-status-card.log"
"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "${MOLLY_ROOT}\qq-whale\tools\restart-dsh-sanitize.ps1" -DelaySeconds 20 >> "${MOLLY_ROOT}\qq-whale\out\restart-status-card.log" 2>&1
echo done %DATE% %TIME% >> "${MOLLY_ROOT}\qq-whale\out\restart-status-card.log"
