# capture.ps1 — 全主屏截图（DPI 感知），用于自验 overlay 效果
param([string]$Out, [int]$WaitMs = 0)
$ErrorActionPreference = 'Stop'
if (-not $Out) { $Out = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'shot.png' }
Add-Type -AssemblyName System.Drawing
if (-not ('DpiHelper' -as [type])) {
  Add-Type -Namespace '' -Name 'DpiHelper' -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(System.IntPtr v);
'@
}
[void][DpiHelper]::SetProcessDpiAwarenessContext([IntPtr](-4))
if ($WaitMs -gt 0) { Start-Sleep -Milliseconds $WaitMs }
Add-Type -AssemblyName System.Windows.Forms
$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($b.X, $b.Y, 0, 0, $bmp.Size)
$g.Dispose()
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
Write-Output "shot=$Out"
