# v1.2.0 正式版 发布说明（2026-12-05）

> 上一正式版：`v1.1.9`（2026-11-26）。
>
> 这一版是把「她自己报平安」补齐的一版：**每天定时把今天的用量和状态画成一张卡片发到群里**（也可以随时 `#报表` 现画一张），**群里 `#菜单` 终于会回**（以前只认私聊和 `@我 #`），**控制台多了一个「停 / 恢复 SoVITS」开关**（打游戏前腾显存，不用再开整个游戏模式）。另外修掉一个很隐蔽的坑：**配置文件带 UTF-8 BOM 时会被当成读不出来**，看门狗因此误判 QQ 掉线，每 30 分钟重登一次。

---

## 一、新能力：每日状态卡片（`lib/status-card.js`）

> 主人 m00506：「每天都让茉莉做今日用量和状态的卡片发到群里」；m00807：「G4 吧，现在就先发一版，然后每隔 3 小时发一次」。

- 新增 `lib/status-card.js`（零依赖 ESM），四个出口：
  - `collect({ dataDir })`：读当天 `trace/replies-YYYY-MM-DD.jsonl` 按 `stage` 分桶（`delivered` 取 `ms` 算分位 / 迟到分桶 / 每小时分布，`aborted` 计被打断，`model-null` 计空返回，`start` 计决定开口次数）；再读 `budget.json`、`spare-budget.json` 和 `/api/overview`（拿群数、记忆条数、表情数）。
  - `renderHtml(d)`：G4「海报式」模板（墨黑极光底 + 薄荷/紫，堆叠色带 + 三个巨数字 + 每小时柱），1080×1350、深色安全区。
  - `render(html, outPng)`：无头 Edge 截图（`--force-device-scale-factor=2`，产物 2160×2700，单张约 2 秒）。
  - `sendCard({ dataDir, logger, client, target })`：走 OneBot `sendGroupMsg` / `sendPrivateMsg` 发 `[CQ:image,file=file:///…]`。
- **口径说明（容易看错的地方）**：卡片上的「N 句回话」是**气泡数**，`delivered` 是**轮数** —— 一轮常拆 2~3 颗气泡。所以副行写「M 轮送达（一轮常拆 2–3 颗气泡）· 决定开口 K 次」，不再让人以为她一天只说四十来句。
- 定时器在 `lib/main.js` 的 `boot()` 里：读 `data/qq-whale/status-card.json` 的 `intervalHours`（默认 3）建 `setInterval`，`unref()` 不挡退出；先判 `!engine || !state.connected || !config.enabled`（**你点了「停止」就不发**）；每次 tick 的结果写 `${MOLLY_ROOT}\out\status-card.log`，含 boot 行「已装载，每 N 小时发群 …，下次约 …」。
- 配置示例（`<dataDir>/status-card.json`）：

  ```json
  { "enabled": true, "group": "666666666", "intervalHours": 3, "outDir": "${MOLLY_ROOT}\\out\\cards" }
  ```

## 二、新能力：群里的 `#菜单` 与 `#报表`

> 主人 m01173：「这个报表做成口令也可以触发吧，加到 #菜单」；m01272 截图：群里 `#菜单` 和 `@Molly #菜单` 都没反应，只有 `@Molly #` 回了玩具菜单。

- **为啥之前不回**：`lib/hash-commands.js` 的 `handleGroup()` 只认 `parsed.trigger === 'molly'`（即 `#molly` 开头），其余 `#` 命令一律 `return false` 漏给聊天链路；而 `@我 #菜单` 又因为 `messageText()` 遇到 at 段返回 `null`，被玩具菜单接走。
- 现在：
  - `#报表` / `#状态卡` / `#report` / `#card` → 现场画一张卡片发回当前会话；**群里只有主人和管理员能触发**，20 秒冷却（`CARD_COOLDOWN_MS`），私聊谁都能用。
  - 群里 `#菜单` → 群版菜单 `menuTextGroup()`：`#molly` 一行摘要、`#报表`（主人/管理员）、`@我 #`（小玩具菜单），并说明其余命令只在私聊有效；30 秒节流。
  - `stripAtSelf()`：只剥**开头**连续指向自己的 at 段 → `@我 #菜单` = `#菜单`、`@我 #报表` = `#报表`、`@我 #`（剥完为空）仍留给玩具菜单。
- 失败也有话说：没数据回「卡片没出来——今天还没有数据。」，出图失败回「卡片没出来——出图失败：<原因>。」，不许静默。

## 三、新能力：控制台「停 / 恢复 SoVITS」

> 主人 m01413：「停 SoVITS 并关闭其看门狗 的功能帮我做到控制台里」。

- 设置页「储存与占用」卡片新增一行：`SoVITS 在跑（127.0.0.1:9880）/ 没在跑 · 看门狗保活：开着 / 已关` + 两个按钮。
- 后端 `tools/console-server.mjs` 新增动作 `mem/sovits-state`、`mem/sovits-stop`、`mem/sovits-start`：
  - **停之前先关保活**（`watchdog-config.json` 的 `voiceKeepAlive=false`），否则看门狗一分钟内会把它拉回来 —— 这是这个功能唯一的坑；
  - 停：先 `GET /control?command=exit` 优雅退出，8 秒不走再按端口硬杀；
  - 起：把 `voiceKeepAlive` 打开后 detached 拉 `tools/voice-sovits-start.ps1`，实测 **15 秒**后 9880 重新监听。
- 和游戏模式的区别：游戏模式是总闸（还会禁语音、点歌、嵌入 sidecar），这个开关**只动 SoVITS**，适合「打游戏前腾点显存，但还想让她说话」。

## 四、修：配置文件带 BOM 时被当成「读不出来」

- 现象：看门狗每 30 分钟把 QQ 重登一遍（`snowluma-boot.log` 一天四轮），而同一时刻手工打 `/get_login_info` 是 200。
- 根因：`watchdog-config.json` 被 PowerShell 5.1 的 `Set-Content -Encoding UTF8` 写成了 **UTF-8 带 BOM**；`readJson()` 直接 `JSON.parse` → 抛错 → 静默回退默认配置 → `snowluma.token` 变成空串 → 探测拿到 `HTTP 401 unauthorized` → 判 `unreachable` → 重启 SnowLuma + QQ。**掉线是我们自己造成的，不是腾讯踢的。**
- 修：`tools/watchdog.mjs` 的 `readJson()` 先剥 `\uFEFF`，`loadConfig()` 在「配置存在但解析为空」时写日志不再静默；`tools/console-server.mjs` 读 token 和通用 `readJson()` 同样剥 BOM（否则控制台「QQ 客户端」永远显示未登录，而「Molly 链路」是绿的，看起来自相矛盾）。
- 顺手把机器上另外 6 个被 node 读取的 BOM 坏 JSON 也去了 BOM（`dist/console.json`、`out/voice-sovits-status.json`、`out/state-live.json`、`out/memory-backup-status.json`、`out/tune-ops-tasks.json`、`out/ledger-isolated-console.json`）。

---

## 升级方式

- 插件：控制台「检查更新」→ 拉到新版本后**重启 DSH 宿主**（插件的 `lib/` 是启动时装载的，换文件不重启不生效）。
- 控制台 / 看门狗：改的是 `tools/` 下的独立进程，**重启控制台进程**（`Molly-Console` 计划任务）与看门狗（`Molly-Watchdog`）即可。
- 桌面 exe：`<Version>` 已改 1.2.0；`FALLBACK_VERSION` 同步改 1.2.0（exe 模式读不到 `package.json` 时显示它）。

## 验证

```powershell
# 1) 静态自测（不联网、不发消息）
node tools/test-status-card.mjs      # 取数 + 出图到 out/cards/status-test.png
node tools/test-hash-card.mjs        # #报表/#菜单/at 前缀/冷却/权限

# 2) 定时器是否真的装载（重启后看这一行）
Get-Content ${MOLLY_ROOT}\out\status-card.log -Tail 20
# 期望：boot：已装载，每 3 小时发群 666666666，下次约 2026/12/5 18:05:00

# 3) 群里试： #菜单 / #报表 / @我 #菜单

# 4) 控制台 SoVITS 开关
curl http://127.0.0.1:19392/api/action/mem/sovits-state
```

## 退回

- 关掉每日卡片：把 `data/qq-whale/status-card.json` 的 `"enabled"` 改 `false`（**不用重启**，下一 tick 自己跳过）。
- 整体退回：`git checkout v1.1.9` 后按「升级方式」重启；`status-card.json` 留着也不会被旧版读取。
