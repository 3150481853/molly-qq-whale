# 自动游戏模式（game-mode-auto）

**做什么**：打开游戏 → 自动让 Molly 进入游戏模式（关语音、停 SoVITS/嵌入 sidecar）；游戏退出 → 等一会儿自动退出游戏模式。

**为什么这么做**：Molly 的游戏模式开关只有一个真源 —— 插件数据目录下的 `game-mode.json`。
插件里的 `startGameModeSupervisor()` 每 5 秒对一次盘，状态一变就自己 apply（关语音/点歌、关 watchdog 语音保活、停 9880/8791）。
所以这里**不碰任何接口、不需要管理员**，只是原子地写那一个 JSON 文件。

---

## 数据目录怎么找（先看这个）

`game-mode.json` 与 `game-mode-auto.log` 都写在**插件的数据目录**里。本工具按下面顺序找：

1. 环境变量 `MOLLY_DATA_DIR`（你的插件 `dataDir` 是自定义路径时，装之前先 `setx MOLLY_DATA_DIR "<那个路径>"`）；
2. 仓库同级的 `..\data\qq-whale`（作者机的布局：`${MOLLY_ROOT}\qq-whale` + `${MOLLY_ROOT}\data\qq-whale`）；
3. 插件默认的 `%USERPROFILE%\.dsh\qq-whale`。

控制台也读同一个文件，所以三者必须指到同一处 —— 不一致时表现是「监听器写了状态，但控制台开关不动」。

## 文件

| 文件 | 作用 |
| --- | --- |
| `game-mode-auto.ps1` | 监听器本体：轮询进程 → 判定"在打游戏" → 写 `game-mode.json` |
| `config.example.json` | 配置样板：库根目录、黑白名单、轮询间隔、退出宽限、屏幕提示开关（复制成 `config.json` 再改） |
| `overlay.ps1` | 屏幕中下方的 HUD 提示条（深色锐角面板 + 中央涡轮叶片转动）；`-AllMonitors` 时每块屏各弹一条 |
| `capture.ps1` | 全屏截图小工具（自验提示条用） |
| `restart.ps1` | 改完配置重启监听器 |
| `start-hidden.vbs` | 无窗口启动器（自定位，直接以 SW_HIDE 起 PowerShell，登录时不闪黑框） |
| `install-game-mode-auto.ps1` / `.cmd` | 安装/卸载自启（计划任务被拒时自动退到启动文件夹） |
| `<数据目录>\game-mode-auto.log` | 运行日志（超过 512KB 自动滚到 `.log.1`） |

## 怎么判定"在打游戏"

两个信号，任一命中即算（都不需要维护大名单）：

1. **进程的 exe 落在已知游戏库目录下**（`config.json` 的 `libraryRoots`；不写这一项时自动从 Steam/Epic/WeGame/Xbox 的注册表与 `libraryfolders.vdf` 里发现库根），**并且**该进程有主窗口
   —— 加"有窗口"是为了排除 Wallpaper Engine 这类常驻后台件；
2. **进程名在 `exeWhitelist` 里**（给散装/绿色/非库安装的游戏兜底）。

`exeBlacklist` 用来压掉已知会误触发的常驻程序（Steam/Epic/WeGame 启动器、Wallpaper Engine、Overwolf 的 R6 追踪器等）。

## 常用命令

在本目录下执行（`$ps1 = .\game-mode-auto.ps1`）：

```powershell
$ps1 = Join-Path $PSScriptRoot 'game-mode-auto.ps1'

# 现在算不算"在打游戏"？会命中谁？（只读，不改状态）
powershell -NoProfile -ExecutionPolicy Bypass -File $ps1 -SelfTest

# 当前游戏模式状态 + 自启项 + 日志尾
powershell -NoProfile -ExecutionPolicy Bypass -File $ps1 -Status

# 演练：假装 cs2.exe 在跑，前台跑 60 秒看看会不会拨开关
powershell -NoProfile -ExecutionPolicy Bypass -File $ps1 -Simulate cs2.exe -MaxSeconds 60
```

## 加一个新游戏 / 修误判

先 `copy config.example.json config.json`，然后改 `config.json`：

- 新装的游戏不在库里 → 把它的进程名加进 `exeWhitelist`，例如 `"exeWhitelist": ["somegame.exe"]`；
- 某个程序老是误触发 → 把它加进 `exeBlacklist`；
- 整块新库（比如另装一块盘）→ 把库根目录加进 `libraryRoots`。

改完**重启监听器**才生效：

```powershell
# 停
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -match 'game-mode-auto\.ps1' -and $_.CommandLine -notmatch '-Command' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
# 起（无窗口）
wscript.exe //nologo //B "<本目录>\start-hidden.vbs"
```

或者直接跑 `.\restart.ps1`。

## 自启 / 卸载

```cmd
install-game-mode-auto.cmd
install-game-mode-auto.cmd -Uninstall
```

安装时先试**计划任务** `Molly-GameModeAuto`；任务注册被系统拒绝（`Access is denied`，常见于受限账户/策略）时，
自动退成**启动文件夹快捷方式** `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Molly-GameModeAuto.lnk`
—— 登录后一样自动跑，而且因为没有控制台子系统进程，不会闪窗。

## 屏幕提示（HUD 条）

进出游戏模式时会在**每块屏幕的中下方**各弹一条提示，2~3 秒后自己淡出：

- 进游戏：深色锐角面板 + 红橙霓虹描边，中央 7 片金属涡轮叶片**转得快**（0.85s/圈），右侧写「已开启」；
- 出游戏：同一套版式换成冷蓝配色，叶片转慢，写「已退出」。

多屏做法：`overlay.ps1 -AllMonitors` 会枚举所有显示器，给**每块屏各开一个独立实例**
（窗口按 DPI 换算成真实像素定位，缩放不同的屏也不会歪到别的屏上去）。
关掉只用主屏：配置里 `notifyAllMonitors = false`。

它是**不抢焦点、不挡鼠标**的（`WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW`），
所以按着 WASD 时弹出来不会把游戏切到窗口化、也不会吃掉一次点击。

```powershell
$ov = Join-Path $PSScriptRoot 'overlay.ps1'

# 预览（进游戏前先看效果）
powershell -NoProfile -ExecutionPolicy Bypass -File $ov -Kind on  -KeepSeconds 5
powershell -NoProfile -ExecutionPolicy Bypass -File $ov -Kind off -KeepSeconds 5

# 每块屏幕都弹 / 只弹第二块屏
powershell -NoProfile -ExecutionPolicy Bypass -File $ov -Kind on -AllMonitors -KeepSeconds 5
powershell -NoProfile -ExecutionPolicy Bypass -File $ov -Kind on -MonitorIndex 1 -KeepSeconds 5

# 离屏渲染一张设计稿（不弹窗，桌面锁屏也能用）
powershell -NoProfile -ExecutionPolicy Bypass -File $ov -Kind on -RenderPath (Join-Path $PSScriptRoot 'render-on.png')

# 自测兜底：故意不启淡出计时器，看它会不会被看门狗杀掉（应 ~13s 消失）
powershell -NoProfile -ExecutionPolicy Bypass -File $ov -Kind on -KeepSeconds 3 -HangTest
```

### 为什么它不会变成「常驻」

窗口收尾靠 `DispatcherTimer`，但**游戏独占全屏时 DWM 合成被游戏接管**，透明窗口可能卡在 `Show()/Loaded` 上，计时器根本不转 —— 2026-12-12 真出现过一排 HUD 挂着两分钟不消失。所以另有一条兜底：

- `HudWatchdog.Arm(ms)`（脚本内 C# 类型，纯 .NET 后台线程，不依赖 WPF 也不依赖 runspace）在 `KeepSeconds + 10` 秒后**无条件** `Environment.Exit(0)`；
- 真走到兜底时会在 `%TEMP%\molly-hud-hang.log` 记一行 `hard-timeout pid=…`（没有这一行就说明是正常淡出）；
- 想改余量用 `-HardTimeoutSeconds`（0 = 自动）；
- 监听器弹新提示前会清掉**跑超过 30 秒**的旧 HUD 进程，避免多批叠在一起。

单实例：监听器用全局互斥 `Local\Molly-GameModeAuto`，**同一台机器同时只能有一个**在跑；要跑测试实例（比如把 `MOLLY_DATA_DIR` 指到临时目录）得先把真实监听器停掉。

配置里对应四项：

| 键 | 默认 | 含义 |
| --- | --- | --- |
| `notify` | `true` | 总开关 |
| `notifySeconds` | `3` | 停留秒数 |
| `notifyWhenOff` | `true` | 退出游戏时是否也弹（嫌吵可设 `false`） |
| `notifyAllMonitors` | `true` | 每块屏都弹；设 `false` 就只弹主屏 |

想换文案/配色/大小，改 `overlay.ps1` 顶部那段"文案与配色"和 XAML 里的 `600 × 160` 尺寸即可；
叶片形状是脚本里 `New-BladePath()` 按极坐标算出来的（半径 11→34、扫掠 46°、叶片宽 24°），
想更密就改 `foreach ($a in 0, 51.4, ...)` 那行角度表。

## 哪些游戏必须进白名单（重要）

默认靠"进程的 exe 路径落在游戏库根下 + 它自己有窗口"来认游戏。这条路对**反作弊保护进程**不成立：
瓦罗兰特（VALORANT）就是典型——它由 Vanguard 保护，普通权限连它的 `Path` 都读不到（返回空），
所以路径匹配永远失败，只能按 **exe 名**认。

`config.example.json` 里已经带了这组：

```json
"exeWhitelist": ["valorant.exe", "valorant-win64-shipping.exe"]
```

再加一个游戏（关游戏后改，改完重启监听器）：

```powershell
$c = Join-Path $PSScriptRoot 'config.json'
$j = Get-Content $c -Raw -Encoding UTF8 | ConvertFrom-Json
$j.exeWhitelist = @(@($j.exeWhitelist) + 'XXX.exe') | ForEach-Object { $_.ToLower() } | Select-Object -Unique
$j | ConvertTo-Json -Depth 6 | Set-Content $c -Encoding UTF8
# 然后重启监听器（会自己读新配置）
.\restart.ps1
```

判断某个游戏要不要进白名单：看它进程的 `Path` 能不能读到（`(Get-Process XXX).Path` 报错/为空就是要）。

## 行为细节

- 轮询 8 秒（`pollSeconds`），游戏退出后 **90 秒**宽限（`exitGraceSeconds`）才关 —— 防止切桌面/看攻略时语音被反复重启；
- **手拨开关也弹提示**：监听器每 0.5 秒瞄一眼 `game-mode.json` 的 `at`，不管是谁改的（自动还是你在控制台点）都走同一套"对账 → 提示"逻辑，实测延迟 **约 0.45 秒**；启动那一刻盘上的现状算"现状"，不会被误当成手改；
- 进程扫描用一趟 `EnumWindows` 拿到"有可见窗口的进程"再逐个核对路径（480 个进程从 ~1.2s 降到几毫秒），所以整轮 8 秒里绝大部分时间其实在睡觉，不会白烧 CPU；
- 写状态文件用 `写 .tmp → Move-Item -Force` 原子替换，Molly 那边不会读到半截 JSON；
- 状态文件里带 `auto:true` 和 `why`（如 `game:cs2.exe` / `game-exit`），方便事后查是谁拨的；
- **尊重手动操作**：如果在这期间有人在控制台手动拨过开关（文件的 `at` 变了且不是我们写的），这一轮游戏进出就不再自动拨，等下次游戏真正开始/结束时再接管；
- 单实例：`Local\Molly-GameModeAuto` 互斥量，重复启动直接退出。

## 为什么不做成卡巴那种内核级

卡巴斯基能"知道你在打游戏"是因为它有内核驱动 + 自己的云白名单，装的时候就要了最高权限。
这套监听器是用户态、零权限、纯文件协议的取巧方案：覆盖主流情况（库目录 + 白名单），
误判代价只是"语音被关掉一会儿"，不会破坏任何东西。
