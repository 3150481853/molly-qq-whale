@echo off
REM One-shot: make the outbound-sanitize patch take effect by restarting DSH
REM (spawned detached through restart-sanitize-hidden.vbs -> explorer.exe, so it
REM  survives the DSH process tree being stopped).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "${MOLLY_ROOT}\qq-whale\tools\restart-dsh-sanitize.ps1" -DelaySeconds 15 >> "${MOLLY_ROOT}\qq-whale\out\restart-sanitize.cmd.log" 2>&1