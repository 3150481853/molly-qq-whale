' Molly one-shot restarter (outbound-sanitize patch).
' Keep this file ASCII-only: wscript reads .vbs as ANSI, non-ASCII bytes break parsing.
Option Explicit
Dim TARGET, sh
TARGET = "${MOLLY_ROOT}\qq-whale\tools\restart-dsh-sanitize.cmd"
Set sh = CreateObject("WScript.Shell")
' 0 = hidden window, False = do not wait
sh.Run "cmd.exe /c """ & TARGET & """", 0, False