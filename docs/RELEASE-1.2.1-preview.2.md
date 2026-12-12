# v1.2.1-preview.2 预览版 发布说明（2026-12-12）

> 上一版：`v1.2.1-preview.1`（2026-12-11）。
>
> 这一版只做一件事：**修掉 preview.1 里「游戏模式 HUD 变成常驻不消失」**。判定、动作、控制台联动、双屏布局都没动，装了 preview.1 的只换 `tools/game-mode-auto/` 两个脚本即可。

---

## 一、现象

进游戏/出游戏时弹的那条 HUD 提示条，**偶尔会一直挂在屏幕中下方不消失**——不是叠一条两条，是同一批（每块屏一条）一起挂住，几十秒到几分钟都在，切回游戏也还在。

## 二、根因

HUD 是一个 WPF 透明窗口（`AllowsTransparency`），收尾全靠 `DispatcherTimer` 到点触发淡出动画、再 `Close()`。问题是：

1. **游戏独占全屏时 DWM 合成被游戏接管**，透明窗口的 `Show()` / `Loaded` 可能卡住不返回，`DispatcherTimer` 这一轮**根本不转** → 淡出永远不触发，窗口就钉在屏幕上；
2. 即使窗口起来了，`Tick` 里任何一步抛异常（动画对象、命名元素找不到）也会跳过整个收尾流程，结果一样。

单靠 WPF 自己的计时器没有「保底」，所以只要碰到这两种情况，窗口就成了常驻。

## 三、修法（三道保险）

| 保险 | 做法 |
| --- | --- |
| **进程内看门狗** | 新增 `HudWatchdog.Arm(ms)`：脚内嵌的 C# 类型，起一个 `.NET` 后台线程，到点**无条件** `Environment.Exit(0)`。不依赖 WPF、不依赖 PowerShell runspace，所以窗口卡死也拦得住。默认 `KeepSeconds + 10` 秒（缺省 3 秒 → 13 秒），可用 `-HardTimeoutSeconds` 改。真走到这条兜底时会在 `%TEMP%\molly-hud-hang.log` 记一行 `hard-timeout pid=…`——没有这行就说明是正常淡出。 |
| **收尾必须关窗** | `DispatcherTimer` 的 `Tick` handler 整体包 `try/catch`，动画/命名出任何问题都直接 `Close()`，不再出现「跳过收尾」。 |
| **监听器清场** | `Show-Hint` 弹新提示前，先清掉**跑超过 30 秒**的旧 HUD 进程（正常 3~5 秒就该没了），避免多批叠成一片。 |

配套自测开关：`-HangTest`（故意不启淡出，专测看门狗）。

## 四、验证

| 用例 | 结果 |
| --- | --- |
| 正常 `-KeepSeconds 3` | 4.45s 自退，兜底日志为空 |
| `-HangTest`（模拟卡死，`KeepSeconds 3` → 兜底 13s） | 13s 被硬杀，日志 `hard-timeout pid=…` |
| `-AllMonitors -HangTest` | 每屏一个子进程同时自毁，参数正确转发 |
| 隔离数据目录端到端（拿 `notepad.exe` 当游戏） | 开：2 条 HUD 出现、2.2s 内归零；关：1.6s 落地并弹退出提示 |
| 真实监听器（游戏仍开着时重启） | 正常判到游戏、写状态，HUD 数 0，无残留进程 |

## 五、升级

- 只覆盖 `tools/game-mode-auto/`（`overlay.ps1`、`game-mode-auto.ps1`）即可，其余文件跟 preview.1 一样。
- 覆盖完 `tools/game-mode-auto/restart.ps1` 重启监听器（或直接停掉旧进程让它自启）。
- 已经在跑 HUD 的：先 `Get-Process powershell | Where-Object { $_.CommandLine -like '*overlay.ps1*' } | Stop-Process` 清一遍，再重启监听器。

## 六、回退

- 单退这一版：把 `tools/game-mode-auto/overlay.ps1`、`game-mode-auto.ps1` 换回 preview.1 的原文件（同目录备份 `.bak-20261212-1306` 就是 preview.1 的版本），然后 `restart.ps1`。**注意：换回后常驻问题会回来。**
- 只想去掉 HUD：`config.json` 里 `notify: false`（监听器不用重启，下一轮生效）。
- 整版不想要自动游戏模式：`install-game-mode-auto.cmd -Uninstall` 后删 `tools/game-mode-auto/`。

## 七、这一版不含什么

- 不含重编的 `Molly.exe`（桌面壳仍是上一版，只改了版本串）。
- 不含「独占全屏时不弹 HUD」的抑制逻辑：分不清独占全屏和「无边框窗口」（后者是能看见的），所以保持原样，靠看门狗兜住。
- 采集/上报逻辑与 preview.1 相同：包里 `tools/release-assets.mjs` 打包时已做脱敏（本机路径、QQ 号、用户名），无证书、无历史数据库、无 `config.json`（只带 `config.example.json`）。
