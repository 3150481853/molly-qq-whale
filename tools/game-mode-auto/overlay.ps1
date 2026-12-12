<#
  overlay.ps1 — 屏幕中下方的「游戏模式」提示（紧凑 HUD 条 + 中央涡轮风扇）。

  设计语言参考手机厂的游戏模式 HUD（红魔 / 小米 / OPPO / iQOO 那一类）：
  深色半透底 + 锐角切边 + 霓虹渐变描边 + 青色细则线 + 两端尖角括号。
  中央圆徽里是 6 片细长涡轮叶片在转（金属亮面 + 霓虹勾边），叶片锐利、不糊。

  特性：
    * 不抢焦点、不挡鼠标（WS_EX_NOACTIVATE | WS_EX_TRANSPARENT），不进 Alt-Tab
    * 每块屏幕中下方各一条（-AllMonitors），淡入 → 停一会儿（默认 2s）→ 减速淡出并自毁
    * 纯矢量绘制，不用外部素材

  用法：
    powershell -NoProfile -ExecutionPolicy Bypass -File overlay.ps1 -Kind on
    powershell -NoProfile -ExecutionPolicy Bypass -File overlay.ps1 -Kind off
    ... -KeepSeconds 6
    ... -AllMonitors            # 每块屏幕都弹（多屏默认走这个）
    ... -MonitorIndex 1         # 只弹在某一块屏（0 是多屏枚举顺序里的第一块）
    ... -RenderPath out.png     # 离屏渲染一张设计稿（不弹窗）
#>
[CmdletBinding()]
param(
  [ValidateSet('on','off')][string]$Kind = 'on',
  [string]$Text = '',
  [int]$KeepSeconds = 0,
  [string]$RenderPath = '',
  [int]$MonitorIndex = -1,
  [switch]$AllMonitors,
  [int]$HardTimeoutSeconds = 0,   # 0 = 自动（KeepSeconds + 10），测试可指定
  [switch]$HangTest               # 仅自测：故意不启淡出计时器，验证兜底能自毁
)

# ---------------- 多屏：一个入口，每块屏各开一个自己的实例 ----------------
if ($AllMonitors) {
  Add-Type -AssemblyName System.Windows.Forms
  $n = [System.Windows.Forms.Screen]::AllScreens.Count
  for ($mi = 0; $mi -lt $n; $mi++) {
    $childArgs = @(
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
      '-File', $PSCommandPath, '-Kind', $Kind, '-KeepSeconds', [string]$KeepSeconds,
      '-MonitorIndex', [string]$mi
    )
    if ($Text) { $childArgs += @('-Text', $Text) }
    if ($HardTimeoutSeconds -gt 0) { $childArgs += @('-HardTimeoutSeconds', [string]$HardTimeoutSeconds) }
    if ($HangTest) { $childArgs += '-HangTest' }
    try { Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList $childArgs | Out-Null } catch { }
  }
  return
}

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

if (-not ('NativeMethods' -as [type])) {
  Add-Type -Namespace '' -Name 'NativeMethods' -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
public static extern int GetWindowLong(System.IntPtr hWnd, int nIndex);
[System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
public static extern int SetWindowLong(System.IntPtr hWnd, int nIndex, int dwNewLong);
'@
}

# ---------------- 多屏：先声明 Per-Monitor V2 ----------------
# 不声明的话，Windows 会把 1920x1080 报成 1707x1067 这种"缩放后"的假尺寸，副屏位置全歪
if (-not ('OvDpi' -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

[StructLayout(LayoutKind.Sequential)]
public struct OvRect { public int Left; public int Top; public int Right; public int Bottom; }

public static class OvDpi {
  [DllImport("user32.dll", SetLastError = true)]
  public static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);

  [DllImport("user32.dll", SetLastError = true)]
  private static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);

  [DllImport("user32.dll", SetLastError = true)]
  private static extern bool GetWindowRect(IntPtr hWnd, out OvRect r);

  public static int WindowWidth(IntPtr h) {
    OvRect r;
    if (!GetWindowRect(h, out r)) return 0;
    return r.Right - r.Left;
  }

  // 只挪位置，尺寸和 Z 序都不动，也不抢焦点
  public static void MoveTo(IntPtr h, int x, int y) {
    SetWindowPos(h, IntPtr.Zero, x, y, 0, 0, 0x0015);
  }
}
'@
}
# ---------------- 兜底自毁线程：不依赖 WPF / runspace，到点直接退出本进程 ----------------
# 为什么要有：游戏独占全屏时 DWM 合成被接管，AllowsTransparency 窗口可能卡在 Show()/Loaded，
# DispatcherTimer 完全不转 → 2026-12-12 13:01 出现过 HUD 常驻不消失。
if (-not ('HudWatchdog' -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Threading;

public static class HudWatchdog {
  public static void Arm(int ms) {
    Thread th = new Thread(delegate() {
      try { Thread.Sleep(ms); } catch { }
      try {
        string p = Path.Combine(Path.GetTempPath(), "molly-hud-hang.log");
        File.AppendAllText(p, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  hard-timeout pid=" +
          System.Diagnostics.Process.GetCurrentProcess().Id + Environment.NewLine);
      } catch { }
      Environment.Exit(0);
    });
    th.IsBackground = true;
    th.Start();
  }
}
'@
}

try { [void][OvDpi]::SetProcessDpiAwarenessContext([IntPtr](-4)) } catch { }
if (-not ('System.Windows.Forms.Screen' -as [type])) { Add-Type -AssemblyName System.Windows.Forms }

# ---------------- 文案与配色 ----------------
if (-not $Text) { if ($Kind -eq 'on') { $Text = '已开启' } else { $Text = '已退出' } }
if ($KeepSeconds -le 0) { $KeepSeconds = 2 }

if ($Kind -eq 'on') {
  $neonA      = '#FF2D55'   # 主霓虹（红魔系 正红→橙）
  $neonB      = '#FF9E1B'
  $accentSoft = '#FFD166'
  $cyan       = '#3FE0FF'
  $bladeHi    = '#FFFFFFFF'
  $bladeMid   = '#FFE9EFF8'
  $bladeLow   = '#FFAAB5C8'
  $bladeEdge  = '#99FF8A5A'
  $glowColor  = '#FF3B52'
  $spinSec    = 0.85
} else {
  $neonA      = '#5B7089'
  $neonB      = '#8FB0D0'
  $accentSoft = '#9AC8FF'
  $cyan       = '#5FC8E8'
  $bladeHi    = '#FFF7FAFF'
  $bladeMid   = '#FFCFD8E4'
  $bladeLow   = '#FF8A94A6'
  $bladeEdge  = '#999AC8FF'
  $glowColor  = '#5C86B8'
  $spinSec    = 1.8
}

# 叶片：从中心 (55,55) 向外"掠"出去的涡轮叶片，7 片均布
$cx = 55; $cy = 55
$inv = [Globalization.CultureInfo]::InvariantCulture
function New-BladePath([double]$startDeg) {
  $lead  = New-Object System.Collections.Generic.List[string]
  $trail = New-Object System.Collections.Generic.List[string]
  for ($i = 0; $i -le 12; $i++) {
    $t    = $i / 12
    $angL = $startDeg + 46 * $t
    $angT = $startDeg + 46 * $t - 24 * $t
    $r    = 11 + 23 * [Math]::Pow($t, 0.85)
    $x1 = ($cx + $r * [Math]::Cos($angL * [Math]::PI / 180)).ToString('0.##', $inv)
    $y1 = ($cy + $r * [Math]::Sin($angL * [Math]::PI / 180)).ToString('0.##', $inv)
    $x2 = ($cx + $r * [Math]::Cos($angT * [Math]::PI / 180)).ToString('0.##', $inv)
    $y2 = ($cy + $r * [Math]::Sin($angT * [Math]::PI / 180)).ToString('0.##', $inv)
    $lead.Add("$x1,$y1")
    $trail.Add("$x2,$y2")
  }
  $back = $trail.ToArray()
  [array]::Reverse($back)
  return 'M ' + ($lead -join ' L ') + ' L ' + ($back -join ' L ') + ' Z'
}

$bladeXaml = ''
foreach ($a in 0, 51.4, 102.9, 154.3, 205.7, 257.1, 308.6) {
  $g = New-BladePath $a
  $bladeXaml += @"
        <Path Stroke="$bladeEdge" StrokeThickness="0.7">
          <Path.Fill>
            <LinearGradientBrush StartPoint="0.15,0.1" EndPoint="0.9,0.95">
              <GradientStop Color="$bladeHi" Offset="0"/>
              <GradientStop Color="$bladeMid" Offset="0.42"/>
              <GradientStop Color="$bladeLow" Offset="1"/>
            </LinearGradientBrush>
          </Path.Fill>
          <Path.Data><PathGeometry Figures="$g"/></Path.Data>
        </Path>

"@
}
# ---------------- 画面（600 × 160） ----------------
$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="game-mode-overlay" Width="600" Height="160"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ShowInTaskbar="False" Topmost="True" ShowActivated="False"
        ResizeMode="NoResize" Focusable="False" IsHitTestVisible="False" Opacity="0">
  <Canvas Width="600" Height="160">
    <Canvas.RenderTransform><TranslateTransform x:Name="RootShift" Y="0"/></Canvas.RenderTransform>

    <!-- 整体光晕：暗背景里也能看出轮廓 -->
    <Path Fill="$glowColor" Opacity="0.32">
      <Path.Effect><BlurEffect Radius="24"/></Path.Effect>
      <Path.Data><PathGeometry Figures="M 30,80 L 70,44 L 530,44 L 570,80 L 530,116 L 70,116 Z"/></Path.Data>
    </Path>

    <!-- 主体：锐角切边面板 -->
    <Path>
      <Path.Data><PathGeometry Figures="M 22,80 L 64,40 L 536,40 L 578,80 L 536,120 L 64,120 Z"/></Path.Data>
      <Path.Fill>
        <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
          <GradientStop Color="#F2161A24" Offset="0"/>
          <GradientStop Color="#F207090D" Offset="1"/>
        </LinearGradientBrush>
      </Path.Fill>
      <Path.Stroke><LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
        <GradientStop Color="$neonA" Offset="0"/>
        <GradientStop Color="$neonB" Offset="0.5"/>
        <GradientStop Color="$neonA" Offset="1"/>
      </LinearGradientBrush></Path.Stroke>
      <Path.StrokeThickness>1.6</Path.StrokeThickness>
    </Path>

    <!-- 顶部霓虹细线 / 底部青色 HUD 线 -->
    <Path Stroke="$neonB" Opacity="0.6" StrokeThickness="1">
      <Path.Data><PathGeometry Figures="M 100,50 L 500,50"/></Path.Data>
    </Path>
    <Path Stroke="$cyan" Opacity="0.7" StrokeThickness="1.4">
      <Path.Data><PathGeometry Figures="M 100,110 L 500,110"/></Path.Data>
    </Path>

    <!-- 两端尖角括号 -->
    <Path Stroke="$neonA" Opacity="0.95" StrokeThickness="2.4">
      <Path.Data><PathGeometry Figures="M 63,57 L 44,80 L 63,103"/></Path.Data>
    </Path>
    <Path Stroke="$neonA" Opacity="0.95" StrokeThickness="2.4">
      <Path.Data><PathGeometry Figures="M 537,57 L 556,80 L 537,103"/></Path.Data>
    </Path>

    <!-- 文案 -->
    <TextBlock Text="游戏模式" Canvas.Left="110" Canvas.Top="61"
               FontFamily="Microsoft YaHei UI" FontSize="23" FontWeight="Bold"
               Foreground="#FFF5F8FC">
      <TextBlock.Effect><DropShadowEffect Color="#000000" BlurRadius="7" ShadowDepth="1" Opacity="0.65"/></TextBlock.Effect>
    </TextBlock>

    <TextBlock x:Name="LblRight" Text="$Text" Canvas.Left="412" Canvas.Top="61"
               FontFamily="Microsoft YaHei UI" FontSize="23" FontWeight="Bold"
               Foreground="$accentSoft">
      <TextBlock.Effect><DropShadowEffect Color="#000000" BlurRadius="7" ShadowDepth="1" Opacity="0.65"/></TextBlock.Effect>
    </TextBlock>

    <!-- 中央涡轮徽章（110） -->
    <Canvas Canvas.Left="245" Canvas.Top="25" Width="110" Height="110">
      <Canvas.RenderTransform><TranslateTransform x:Name="BadgeShift" Y="0"/></Canvas.RenderTransform>

      <Ellipse x:Name="Glow" Width="112" Height="112" Canvas.Left="-1" Canvas.Top="-1" Fill="$glowColor" Opacity="0.28">
        <Ellipse.Effect><BlurEffect Radius="20"/></Ellipse.Effect>
      </Ellipse>

      <!-- 霓虹轮缘 -->
      <Ellipse Width="94" Height="94" Canvas.Left="8" Canvas.Top="8">
        <Ellipse.Stroke><LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
          <GradientStop Color="$neonA" Offset="0"/>
          <GradientStop Color="$neonB" Offset="0.55"/>
          <GradientStop Color="$neonA" Offset="1"/>
        </LinearGradientBrush></Ellipse.Stroke>
        <Ellipse.StrokeThickness>2.2</Ellipse.StrokeThickness>
      </Ellipse>

      <!-- 内盘 -->
      <Ellipse Width="88" Height="88" Canvas.Left="11" Canvas.Top="11">
        <Ellipse.Fill>
          <RadialGradientBrush GradientOrigin="0.38,0.3" Center="0.5,0.5" RadiusX="0.8" RadiusY="0.8">
            <GradientStop Color="#FF262B36" Offset="0"/>
            <GradientStop Color="#FF12151D" Offset="0.68"/>
            <GradientStop Color="#FF06070A" Offset="1"/>
          </RadialGradientBrush>
        </Ellipse.Fill>
      </Ellipse>

      <!-- 涡轮叶片组 -->
      <Canvas Width="110" Height="110">
        <Canvas.RenderTransform>
          <RotateTransform x:Name="BladeSpin" Angle="0" CenterX="55" CenterY="55"/>
        </Canvas.RenderTransform>

$bladeXaml
        <!-- 中心轴 -->
        <Ellipse Width="16" Height="16" Canvas.Left="47" Canvas.Top="47">
          <Ellipse.Fill>
            <RadialGradientBrush GradientOrigin="0.32,0.28">
              <GradientStop Color="#FFFFFFFF" Offset="0"/>
              <GradientStop Color="#FFC9D1DE" Offset="0.5"/>
              <GradientStop Color="#FF6C7482" Offset="1"/>
            </RadialGradientBrush>
          </Ellipse.Fill>
        </Ellipse>
        <Ellipse Width="6" Height="6" Canvas.Left="52" Canvas.Top="52" Fill="$neonB" Opacity="0.95"/>
      </Canvas>
    </Canvas>
  </Canvas>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$win = [Windows.Markup.XamlReader]::Load($reader)

# ---------------- 离屏渲染（桌面锁屏时也能自验设计稿） ----------------
if ($RenderPath) {
  $bgBrush = New-Object System.Windows.Media.LinearGradientBrush
  $bgBrush.StartPoint = New-Object System.Windows.Point 0, 0
  $bgBrush.EndPoint = New-Object System.Windows.Point 0, 1
  $bgBrush.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString('#FF2B3038')), 0))
  $bgBrush.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString('#FF101216')), 1))

  $hostPanel = New-Object System.Windows.Controls.Grid
  $hostPanel.Width = $win.Width
  $hostPanel.Height = $win.Height
  $hostPanel.Background = $bgBrush
  $content = $win.Content
  $win.Content = $null
  [void]$hostPanel.Children.Add($content)

  $sz = New-Object System.Windows.Size ($win.Width), ($win.Height)
  $hostPanel.Measure($sz)
  $hostPanel.Arrange((New-Object System.Windows.Rect 0, 0, $win.Width, $win.Height))
  $hostPanel.UpdateLayout()

  $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ([int]$win.Width), ([int]$win.Height), 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
  $rtb.Render($hostPanel)
  $png = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
  $png.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
  $fs = [IO.File]::Open($RenderPath, [IO.FileMode]::Create)
  $png.Save($fs)
  $fs.Close()
  Write-Output "rendered=$RenderPath"
  return
}

# ---------------- 不抢焦点 / 鼠标穿透 ----------------
$win.Add_SourceInitialized({
  $h = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
  $cur = [NativeMethods]::GetWindowLong($h, -20)
  [void][NativeMethods]::SetWindowLong($h, -20, ($cur -bor 0x20 -bor 0x8000000 -bor 0x80))
})

# ---------------- 目标显示器：水平居中、竖着 70% 处 ----------------
$allScr = @([System.Windows.Forms.Screen]::AllScreens)
$scrIdx = $MonitorIndex
if ($scrIdx -lt 0 -or $scrIdx -ge $allScr.Count) {
  $scrIdx = 0
  for ($i = 0; $i -lt $allScr.Count; $i++) { if ($allScr[$i].Primary) { $scrIdx = $i } }
}
$sb = $allScr[$scrIdx].Bounds          # 已经是真实像素了（Per-Monitor V2）
$win.Left = [Math]::Round($sb.X + ($sb.Width - $win.Width) / 2)
$win.Top  = [Math]::Round($sb.Y + $sb.Height * 0.70)

# 窗口真正显示后，按"像素宽"再精确摆一次（缩放比例不同的屏上，DIP 换算会有偏差）
$win.Add_Loaded({
  $h = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
  $pw = [OvDpi]::WindowWidth($h)
  if ($pw -gt 0) {
    [OvDpi]::MoveTo($h, [int]($sb.X + ($sb.Width - $pw) / 2), [int]($sb.Y + $sb.Height * 0.70))
  }
})

# ---------------- 动画 ----------------
$fadeIn = New-Object System.Windows.Media.Animation.DoubleAnimation 0, 1, ([TimeSpan]::FromMilliseconds(180))
$win.BeginAnimation([System.Windows.Window]::OpacityProperty, $fadeIn)

$slideIn = New-Object System.Windows.Media.Animation.DoubleAnimation 20, 0, ([TimeSpan]::FromMilliseconds(300))
$slideIn.EasingFunction = (New-Object System.Windows.Media.Animation.CubicEase -Property @{ EasingMode = 'EaseOut' })
$win.FindName('RootShift').BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $slideIn)
$win.FindName('BadgeShift').BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $slideIn)

$spin = New-Object System.Windows.Media.Animation.DoubleAnimation 0, 360, ([TimeSpan]::FromSeconds($spinSec))
$spin.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
$win.FindName('BladeSpin').BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $spin)

$breathe = New-Object System.Windows.Media.Animation.DoubleAnimation 0.18, 0.40, ([TimeSpan]::FromMilliseconds(760))
$breathe.AutoReverse = $true
$breathe.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
$win.FindName('Glow').BeginAnimation([System.Windows.UIElement]::OpacityProperty, $breathe)

# ---------------- 装上看门狗：不管 WPF 转不转得起来，到点必定消失 ----------------
$hard = $HardTimeoutSeconds
if ($hard -le 0) { $hard = [int]$KeepSeconds + 10 }
if ($hard -lt 3) { $hard = 3 }
try { [HudWatchdog]::Arm($hard * 1000) } catch { }

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds($KeepSeconds)
$timer.Add_Tick({
  try {
  $timer.Stop()
  $slow = New-Object System.Windows.Media.Animation.DoubleAnimation 0, 360, ([TimeSpan]::FromSeconds($spinSec * 3))
  $slow.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
  $win.FindName('BladeSpin').BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $slow)

  $fadeOut = New-Object System.Windows.Media.Animation.DoubleAnimation 1, 0, ([TimeSpan]::FromMilliseconds(400))
  $fadeOut.add_Completed({ try { $win.Close() } catch { } })
  $win.BeginAnimation([System.Windows.Window]::OpacityProperty, $fadeOut)
  } catch {
    # 动画/命名找不到时也不许变成常驻：直接关窗
    try { $win.Close() } catch { }
  }
})
if (-not $HangTest) { $timer.Start() }

[void]$win.ShowDialog()
