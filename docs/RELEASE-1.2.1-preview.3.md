# v1.2.1-preview.3

**一句话**：只修一件发布卫生的事 —— preview.1 / preview.2 的发布包里，作者机的盘符布局与用户名**以「转义写法」原样带了出去**（`'${MOLLY_ROOT}\\data\\qq-whale'` 这种双反斜杠形态），脱敏闸门没拦住。代码行为、插件逻辑、HUD、控制台都没动。

---

## 现象

在 GitHub 上 browse 发布包的源码，随便打开一个 `tools/*.mjs` 或 `plugin/.../lib/*.js`，能看到：

```js
const DATA_DIR = '${MOLLY_ROOT}\\data\\qq-whale';          // tools/daily-card.mjs
const DEFAULT_KEY_FILE = '${MOLLY_ROOT}\\keys\\memory.key'; // plugin/dsh-qq-whale/lib/memcrypt.js
```

这些是「作者机器上的默认值」。它们不涉及令牌、QQ 号、聊天内容，但暴露了作者的目录结构与用户名，而且对任何部署者都是**不可用的死路径**。

## 根因

`tools/build-publish.mjs` 的脱敏规则（`REPLACEMENTS`）全部是**单反斜杠**形态：

```js
[/${MOLLY_ROOT}/gi, '${MOLLY_ROOT}'],   // 这条正则匹配的是文本 `${MOLLY_ROOT}`
```

而 JS / JSON 源码里写默认路径几乎都是**转义写法**——源码文本里是两个反斜杠：

```
'${MOLLY_ROOT}\\data\\qq-whale'   ← 文本层面是 G : \ \ M o l l y …
```

一个反斜杠的正则匹配不到两个反斜杠，于是这些默认值一路原样复制进了发布副本。二次扫描用的是同一套单反斜杠规则，所以也报「命中 0」，闸门形同虚设。

## 修法

| 位置 | 改动 |
| --- | --- |
| `tools/build-publish.mjs` | 新增 `LOCAL_PATH_NEEDLES` + `scrubLocalPaths()`：把每个本机路径同时生成**单反斜杠**与**双反斜杠**两种形态（以及正斜杠形态），在 `sanitize()` 里做纯字符串替换。needle 用 `'G:' + BS + 'Molly'` 拼接构造，不写字面量——否则这一行会被自己的规则替换成占位符。 |
| 同上 | `REPLACEMENTS` 里原来那 8 条字面量路径规则删掉（职责移交 needle 表），只留两条不依赖用户名的泛化规则；`CHECKS` 的 `drive` 复查也改成构造式正则，并新增 `drive-esc` 专查转义形态。 |
| `tools/daily-card.mjs` | 顺手把它写死的 `DATA_DIR` / 默认 `--out` 改成「环境变量 → DSH profile 里配的 dataDir → 插件默认」，不再依赖任何作者机路径（作者机上解析结果不变，仍是 `${MOLLY_ROOT}\data\qq-whale`）。 |

## 验证

- 构建：`node tools/build-publish.mjs` → `第二次扫描：307 文件 / 命中 0`，`307 文件 / 6.27 MB`。
- 全树复查（284 个文本文件）：`${MOLLY_ROOT}`、`<REDACTED>\\<name>`、`<REDACTED>`、`<REDACTED>`、`${MOLLY_ROOT}`、`${MOLLY_ROOT}`、用户名 —— **全部 0 命中**。
- 语法：发布副本里 168 个 `.mjs/.js/.cjs` 全部 `node --check` 通过（占位符替换后没有出现坏字面量）。
- 自指检查：发布副本里的 `build-publish.mjs` 规则行完好（构造式 needle、`drive` / `drive-esc` 检查都在），不再被自己的规则吃掉。
- 实跑：`node tools/daily-card.mjs --json` 在作者机上仍指向 `${MOLLY_ROOT}\data\qq-whale`。

## 已知的、不是这一版引入的东西

- 少数文件里第三方软件的安装路径仍是 `<REDACTED>\QQ\QQ.exe`、`<REDACTED>\GPT-SoVITS-v2pro-20250604` 这种**被兜底替换过的形态**（preview.1 起就这样）：不泄漏真实盘符，只是读起来略钝，部署时按自己的路径改。
- `tools/test-*.mjs` 里的 `file:///${MOLLY_ROOT}/...` 是**自测脚本**的作者机路径，换机器本来就要改；它们不参与插件运行。

## 升级

1. 解压覆盖：`tools/` 与 `plugin/dsh-qq-whale/lib/` 的变化只有上面几处，直接覆盖即可。
2. 部署者**不需要**动自己的配置——这一版没有配置项变化。
3. 若你之前 fork 过 `build-publish.mjs`，请把 `LOCAL_PATH_NEEDLES` / `scrubLocalPaths()` 一并拿过去，否则你的发布包还会带转义写法。

## 回退

- 换回 preview.2 的 `tools/build-publish.mjs` 与 `tools/daily-card.mjs`（同目录 `restore-points\20261210-game-mode-hud\` 里是 preview.3 之前的一整套关键文件）。回退只会让脱敏变弱，功能不受影响。

## 这一版不含什么

- 不含 preview.1 / preview.2 之外的新功能，也没有改动游戏模式判定、HUD、控制台开关同步的任何一行逻辑。
- 不含「独占全屏下不弹 HUD」的抑制逻辑（那需要退役 HUD 实现，见对话里的讨论，尚未做）。
