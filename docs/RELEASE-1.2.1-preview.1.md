# v1.2.1-preview.1 预览版 发布说明（2026-12-11）

> 上一正式版：`v1.2.0`（2026-12-05）。
>
> 这一版主线是**打游戏这件事不用再手动管**：新增「自动游戏模式」—— 开游戏自动进游戏模式（关语音、停 SoVITS/嵌入 sidecar），退出后等宽限期自动关；进出时**每块屏幕的中下方都会弹一条 HUD 提示条**，控制台那个开关也跟着自己动。另外修掉控制台两个真疼的问题：**「多点几次就卡着、整页变灰」**（请求叠加把插件事件循环堵死）和**「游戏模式自己又开启了」**（插件拿旧缓存反向拨开关）。顺带加了自动化浏览器（ego）的守卫：同一个浏览器实例 10 分钟内被你关两次，就不再反复弹窗，改成私聊问你一句。

---

## 一、新能力：自动游戏模式（`tools/game-mode-auto/`）

> 主人：「开启和关闭的时候两个屏幕都显示」「为什么我在控制台手动开不会有（提示）」。

- **判定**（两条任一命中即算，都不用维护大名单）：
  1. 进程 exe 落在已知游戏库根下（Steam / Epic / WeGame / Xbox，未配置时自动从注册表与 `libraryfolders.vdf` 发现），**并且**该进程有主窗口 —— 加「有窗口」是为了不把 Wallpaper Engine 这类常驻件算成游戏；
  2. 进程名在 `exeWhitelist` 里 —— 给散装/绿色游戏、以及**反作弊保护导致读不到 `Path`** 的游戏兜底（瓦罗兰特就是这种，`valorant.exe` / `valorant-win64-shipping.exe` 已默认带上）。
- **动作**：只原子地写插件数据目录下的 `game-mode.json`（`写 .tmp → Move-Item -Force`），插件自己的 supervisor 每 5 秒对盘后 apply。**零接口、零权限、不需要管理员**。
- **节奏**：每 8 秒轮询；游戏退出后 90 秒宽限才关（防切桌面看攻略时语音反复重启）；状态文件带 `auto:true` 与 `why`（`game:xxx.exe` / `game-exit`）。
- **尊重手拨**：盘上 `at` 变了但不是它写的 → 这一轮让位，不跟你抢。
- **可移植**：数据目录按 `MOLLY_DATA_DIR` → 仓库同级 `..\data\qq-whale` → `%USERPROFILE%\.dsh\qq-whale` 依次找；脚本路径全部自定位（`start-hidden.vbs` 从自身位置推），仓库放哪个盘都行。配置样板是 `config.example.json`（复制成 `config.json` 再改）。
- **自启**：`install-game-mode-auto.cmd` 先试计划任务 `Molly-GameModeAuto`，被拒就退成启动文件夹快捷方式；`-Uninstall` 卸干净。

## 二、新能力：屏幕 HUD 提示条（`overlay.ps1`）

- 进游戏：深色锐角面板 + 红橙霓虹描边，中央 **7 片金属涡轮叶片转得快**（0.85s/圈），右侧「已开启」；出游戏：同一版式换冷蓝、叶片转慢、写「已退出」。深色磨砂 + 霓虹描边，参考红魔/小米/iQOO 的游戏模式配色。
- **多屏**：`-AllMonitors` 枚举所有显示器，每块屏各开一个独立实例，按各自 DPI 换算成真实像素定位（150% + 100% 混搭也不会歪到隔壁屏）。
- **不抢焦点、不挡鼠标**：`WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW`，按着 WASD 弹出来不会把游戏切窗口化，也不会吃掉一次点击。
- 停留 3 秒后淡出；`-RenderPath` 可离屏渲一张设计稿（桌面锁屏也能用，不依赖屏幕捕获）。
- **手动拨开关也弹**：监听器每 0.5 秒瞄一眼 `game-mode.json` 的 `at`，不管是它自己拨的、还是你在控制台点的，都走同一套「对账 → 提示」，实测延迟约 0.45 秒；启动那一刻盘上的现状算「现状」，不会被误当成手改。
- 配置四项：`notify`（总开关）/ `notifySeconds`（停留秒数）/ `notifyWhenOff`（退出也弹）/ `notifyAllMonitors`（每块屏都弹）。

## 三、新能力：控制台「游戏模式」开关自动同步

- 以前控制台开关只在打开设置页时读一次，插件改了盘要 F5 才看得到（服务端 `/mem/status` 缓存 20 秒，前端再加 20 秒视图缓存，最坏要 40 秒）。
- 现在前端每 2.5 秒拉一次 `mem/status`，只认盘上真源：开关自动跟、卡片加「已开启」徽标、变了还会弹一句「游戏模式已自动开启 / 已自动退出」。页面切到后台（`document.hidden`）不轮询，切回来立刻补一次。

## 四、修：控制台「多点几次就卡着、整页变灰」

- **现象**：点游戏模式开关 → 转圈 → 「切换失败：没探到 DSH 宿主端口」→ 顶栏「Molly 在线（读取超时）」→ 整页变灰。
- **根因**：`mem/gamemode` 原来同步等插件 8 秒，而关游戏模式要重拉 SoVITS（20~40 秒）→ 必然超时 → 前端回滚报失败，**但插件还在干活**；用户再点 → 请求叠加把插件事件循环占满 → 连探活都失败。叠加的直接原因是 `renderMemControls()` 每次刷新都会把开关的 `disabled` 抹掉。
- **修法**：
  - 服务端改**单飞执行器**：`mem/gamemode` 立刻返回 `{queued}`，后台按「只留最后一次目标」执行；新增只读 `mem/gamemode-status` 给前端查 `{busy, want, last}`；
  - 前端点下去就置灰并记住目标，每 1.2 秒问一次 `busy`，落地才放开 + 弹结果；执行期间 `renderMemControls()` 不再碰这个开关；
  - `proxyPlugin` 连不上先 `forgetHost()` 重探一次（DSH 换端口/重启能自愈）；`mem/status` 在切换在飞时不再按旧真源反向拨。
- **实测**：点开 + 0.25 秒内连点 3 下 → 全部被忽略，2.4 秒落地；关时 6 次连点 + 每 500ms 读状态 → 只跑一次（1.6 秒），`mem/gamemode-status` 最大延迟 1ms，顶栏全程正常。

## 五、修：「游戏模式自己又开启了」

- **根因**：插件 `mem/status` 的「自愈」逻辑拿**旧缓存**当真源（缓存 20 秒 + 视图 20 秒），把你在控制台刚关掉的状态又写回盘上。
- **修**：`readDiskGameMode()` 直接读 `game-mode.json`（读不到才回退缓存），`mem/status` 发现盘上状态变了先跟随再回报，`readGameMode()` 优先盘上真源。现在控制台点一下就是一下，不会被拉回去。

## 六、新能力：自动化浏览器（ego）守卫（`tools/ego-guard.mjs`）

- 背景：DSH 的 ego 浏览器默认带窗口，任何会话一用浏览器工具就会把那个 Edge 窗口翻出来打断你。
- 约定：**同一个实例 10 分钟内被外部关掉 2 次**（只算「活了不到 3 分钟就被关」的，避免把空闲自动关停算成拒绝）→ 进入 `blocked`：之后新实例起来直接静默掐掉，并给主人 QQ 私聊发一条审批请求；主人回「1」或在控制台点「恢复」才解封。
- 接线：看门狗每轮 `checkOnce()` 顺手 `egoTick()`（失败吞掉，绝不影响掉线检测）；控制台设置页新增一行「自动化浏览器：运行中 / 已停用」+「停用 / 恢复」两个按钮（`mem/ego-state`、`mem/ego-allow`、`mem/ego-block`）。

## 七、工程：发布链路补齐

- `tools/build-publish.mjs` 白名单补登 `tools/ego-guard.mjs`（否则 `watchdog.mjs` / `console-server.mjs` 会 import 一个不存在的模块）与 `tools/game-mode-auto/*`（除本机 `config.json` / `games-installed.txt`，只发 `config.example.json`）。
- `tools/game-mode-auto/` 全套脚本去掉作者机绝对路径：`$PSScriptRoot` / `%~dp0` / VBS 自定位；`start-hidden.vbs` 不再中转 `tools\ps-hidden.vbs`，直接以 SW_HIDE 起 PowerShell（少一个依赖文件，也不闪黑框）。
- 版本串三处同步：`tools/console-server.mjs` 的 `FALLBACK_VERSION`、`plugin/dsh-qq-whale/package.json`、`desktop/MollyDesktop.csproj`。

---

## 升级 / 回滚

- **升级**：覆盖 `plugin/`、`console/`、`tools/` 即可（`tools/game-mode-auto/` 是新增目录）。自动游戏模式要不要开机自启，自己跑一次 `install-game-mode-auto.cmd`。
- **只想看提示、不想自动拨开关**：不装自启即可，`overlay.ps1 -Kind on -KeepSeconds 5` 可以单独预览效果。
- **回滚自动游戏模式**：`install-game-mode-auto.cmd -Uninstall`（卸任务/快捷方式并停掉监听器），再把 `tools/game-mode-auto/` 删掉；它只写 `game-mode.json`，没有别的副作用。
- **回滚控制台同步**：`console/console.js` 里删掉 `pollGameMode` 的 `setInterval` 即可（其余功能不受影响）。
- **回滚单飞执行器**：把 `mem/gamemode` 换回同步 `await proxyPlugin(...)` 即可 —— 但那会重新带回「连点卡死」。

## 验证

- `tools/game-mode-auto/game-mode-auto.ps1 -SelfTest`：库根 10 个 / 白名单 2 个 / 候选 0 个（干净态），判定链路正常。
- 单飞执行器：真实点击 + 连点压测（见第四节实测数据），服务端 3 连发只执行 1 次。
- HUD：双屏（2560×1600@150% 主屏 + 2560×1440@100% 副屏）各弹一条，前台窗口全程保持游戏窗口，`WindowFromPoint` 穿透验证通过。
- 控制台同步：盘上改 `game-mode.json` → 4 秒内开关跟动 + 徽标 + toast。
- 数据目录可移植：`start-hidden.vbs` 自定位启动后日志正常落在插件数据目录，`-SelfTest` 通过。
