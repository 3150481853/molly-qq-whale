@echo off
REM install-game-mode-auto.cmd -- register (or -Uninstall) the auto game-mode watcher.
REM ASCII only: cmd.exe reads this file with the console code page.
setlocal
set "PS1=%~dp0install-game-mode-auto.ps1"
if not exist "%PS1%" (
  echo [X] not found: %PS1%
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
endlocal
