Option Explicit
Dim TARGET, sh
TARGET = "${MOLLY_ROOT}\qq-whale\tools\restart-status-now.cmd"
Set sh = CreateObject("WScript.Shell")
sh.Run "cmd.exe /c """ & TARGET & """", 0, False
