' start-hidden.vbs -- launch the game-mode watcher with no visible window.
'
' Self-locating: every path is derived from this file's own folder, so the repo
' can live on any drive / any directory.
'   wscript.exe "<repo>\tools\game-mode-auto\start-hidden.vbs"
'
' Spawns powershell.exe directly: wscript.exe is GUI-subsystem and Run(cmd, 0)
' starts the child with SW_HIDE, so the console window is created already hidden
' (no black box flashing at logon).
' ASCII only, no BOM: wscript reads .vbs with the system ANSI code page.
Option Explicit

Dim sh, fso, here, ps1, cfg, cmd
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

here = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = fso.BuildPath(here, "game-mode-auto.ps1")
cfg = fso.BuildPath(here, "config.json")

cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps1 & """"
If fso.FileExists(cfg) Then cmd = cmd & " -ConfigPath """ & cfg & """"

On Error Resume Next
sh.CurrentDirectory = here
sh.Run cmd, 0, False
If Err.Number <> 0 Then
  WScript.Quit 4
End If
WScript.Quit 0
