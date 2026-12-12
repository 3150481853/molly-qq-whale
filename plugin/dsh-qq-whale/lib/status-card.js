/*
 * 状态卡片（用户 m00889：G4 版式，先发一版，之后每 3 小时发一次）
 *
 * 三件事分得很清楚，谁也不依赖谁：
 *   1) collect()  —— 只读本地文件/本地接口，算出今天真实发生的数字
 *   2) render()   —— 把数字填进 G4 模板，用无头 Edge 截成 PNG
 *   3) send()     —— 走 OneBot send_group_msg，CQ:image 发到群里
 *
 * 为什么要独立成模块而不是塞进 engine：
 *   engine 已经够大了，而这张卡片跟聊天链路一点关系都没有——它坏了
 *   绝不能影响回话。所以这里所有异常都被吞掉并记 debug，由定时器兜底。
 */
import fs from 'node:fs'
import path from 'node:path'
import { spawnSync } from 'node:child_process'

const EDGE_CANDIDATES = [
  'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
  'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
  'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
]

const DEFAULT_SETTINGS = {
  enabled: true,
  group: '666666666',
  intervalHours: 3,
  outDir: '${MOLLY_ROOT}\\out\\cards',
}

function pad(n) {
  return String(n).padStart(2, '0')
}

function ymd(d) {
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
}

function readJson(file) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'))
  } catch {
    return null
  }
}

/** 权重分位（线性插值），ms 已排序 */
function pct(sorted, p) {
  if (!sorted.length) return 0
  if (sorted.length === 1) return sorted[0]
  const idx = (sorted.length - 1) * p
  const lo = Math.floor(idx)
  const hi = Math.ceil(idx)
  if (lo === hi) return sorted[lo]
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (idx - lo)
}

/**
 * 读今天的 trace，按 stage 计数。
 * delivered 才有 ms —— 没送达的那条没有"响应时间"，不能算进分位。
 */
function readTrace(dataDir, day) {
  const file = path.join(dataDir, 'trace', `replies-${day}.jsonl`)
  const out = { delivered: [], aborted: 0, modelNull: 0, starts: 0, parts: 0, hours: {} }
  let text = ''
  try {
    text = fs.readFileSync(file, 'utf8')
  } catch {
    return out
  }
  for (const line of text.split('\n')) {
    if (!line.trim()) continue
    let row
    try {
      row = JSON.parse(line)
    } catch {
      continue
    }
    if (row.stage === 'delivered' && Number.isFinite(row.ms)) {
      out.delivered.push(row.ms)
      // 一轮回复常常拆成好几颗气泡（parts），主人数的「说了几句」是气泡数
      out.parts += Number(row.parts) > 0 ? Number(row.parts) : 1
      const h = String(row.at || '').slice(11, 13)
      if (/^\d\d$/.test(h)) out.hours[h] = (out.hours[h] || 0) + 1
    } else if (row.stage === 'aborted') {
      out.aborted += 1
    } else if (row.stage === 'model-null') {
      out.modelNull += 1
    } else if (row.stage === 'start') {
      // 「她决定要说话」的轮数：delivered + aborted + model-null 加上被合并的
      out.starts += 1
    }
  }
  return out
}

/** 控制台的 /api/overview 是本机最快的汇总口；不通就退化成纯本地文件 */
async function loadOverview() {
  try {
    const res = await fetch('http://127.0.0.1:19392/api/overview', {
      signal: AbortSignal.timeout(4000),
    })
    if (!res.ok) return null
    return await res.json()
  } catch {
    return null
  }
}

export async function collect({ dataDir }) {
  const now = new Date()
  const day = ymd(now)
  const trace = readTrace(dataDir, day)
  const ms = [...trace.delivered].sort((a, b) => a - b)

  const budget = readJson(path.join(dataDir, 'budget.json')) || {}
  const spare = readJson(path.join(dataDir, 'spare-budget.json')) || {}
  const overview = await loadOverview()
  const plugin = overview?.plugin || {}

  const bucket = { fast: 0, mid: 0, slow: 0, worst: 0 }
  for (const v of ms) {
    if (v < 30000) bucket.fast += 1
    else if (v < 60000) bucket.mid += 1
    else if (v < 120000) bucket.slow += 1
    else bucket.worst += 1
  }

  // 每小时只画有量的那几格（最多 7 格，再多字就挤了）
  const hourEntries = Object.entries(trace.hours).sort((a, b) => a[0].localeCompare(b[0]))

  const todayBudget = budget.today || {}
  const tokens = Number(todayBudget.tokens ?? budget.tokens ?? 0)

  return {
    day,
    weekday: '星期' + '日一二三四五六'[now.getDay()],
    clock: `${pad(now.getHours())}:${pad(now.getMinutes())}`,
    count: ms.length,
    bubbles: trace.parts || ms.length,
    starts: trace.starts || 0,
    min: ms.length ? Math.round(ms[0] / 1000) : 0,
    p50: ms.length ? pct(ms, 0.5) / 1000 : 0,
    max: ms.length ? Math.round(ms[ms.length - 1] / 1000) : 0,
    over30: ms.filter((v) => v >= 30000).length,
    aborted: trace.aborted,
    modelNull: trace.modelNull,
    degraded: Number(plugin.metrics?.degradedToday ?? 0),
    spareUsed: Number(spare?.today?.used ?? plugin.spare?.used ?? 0),
    spareCap: Number(plugin.spare?.cap ?? 500),
    tokens,
    model: plugin.model || 'deepseek-v4.1-flash-1017',
    groups: hourEntries.length ? null : null,
    bucket,
    hours: hourEntries,
    memory: Number(plugin.memory?.count ?? 0),
    stickers: Number(plugin.stickers?.count ?? 0),
  }
}

function barHtml(hours) {
  if (!hours.length) return '<div class="h"><div class="cnt">0</div><div class="bar" style="height:4%"></div><div class="lab2">—</div></div>'
  const maxV = Math.max(...hours.map((h) => h[1]))
  return hours
    .map(([h, v]) => {
      const pctH = Math.max(4, Math.round((v / maxV) * 100))
      const hot = v === maxV ? ' hot' : ''
      return `<div class="h${hot}"><div class="cnt">${v}</div><div class="bar" style="height:${pctH}%"></div><div class="lab2">${h}</div></div>`
    })
    .join('')
}

function segHtml(bucket, total) {
  const defs = [
    { n: bucket.fast, label: '30 秒内', bg: 'linear-gradient(180deg,#8bfae2,#3ad6be)', fg: '#04241f' },
    { n: bucket.mid, label: '30–60 秒', bg: 'linear-gradient(180deg,#31ccb6,#1fa294)', fg: '#02221d' },
    { n: bucket.slow, label: '1–2 分钟', bg: 'linear-gradient(180deg,#1b8f86,#12665f)', fg: '#d9fbf5' },
    { n: bucket.worst, label: '2 分钟以上', bg: 'linear-gradient(180deg,#155f5c,#0e4643)', fg: '#cfeae6' },
  ]
  return defs
    .filter((d) => d.n > 0 || total === 0)
    .map((d) => {
      const w = total ? Math.max(6, (d.n / total) * 100) : 25
      return `<div class="seg" style="flex:0 0 ${w.toFixed(1)}%;background:${d.bg};color:${d.fg}"><b>${d.n}</b><i>${d.label}</i></div>`
    })
    .join('')
}

export function renderHtml(d) {
  const words = [
    `${d.bubbles} 句回话`,
    d.over30 ? `${d.over30} 轮慢过半分钟` : '全都不到半分钟',
  ]
  return `<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><style>
  @page{size:1080px 1350px;margin:0}
  *{margin:0;padding:0;box-sizing:border-box}
  body{width:1080px;height:1350px;overflow:hidden;
    font-family:"PingFang SC","Microsoft YaHei","Noto Sans SC",-apple-system,sans-serif;
    -webkit-font-smoothing:antialiased;color:#eef4f5;background:#081114}
  .bg{position:fixed;inset:0;
    background:
      radial-gradient(1100px 760px at 104% -14%,rgba(45,212,191,.24),transparent 62%),
      radial-gradient(900px 700px at -16% 30%,rgba(59,130,246,.14),transparent 66%),
      linear-gradient(174deg,#0b171b 0%,#081114 55%,#0a1a16 100%)}
  .grain{position:fixed;inset:0;opacity:.045;
    background-image:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='180' height='180'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='.9' numOctaves='4'/%3E%3C/filter%3E%3Crect width='100%25' height='100%25' filter='url(%23n)'/%3E%3C/svg%3E")}
  .wrap{position:relative;height:100%;padding:70px 78px 54px;display:flex;flex-direction:column}
  .top{display:flex;justify-content:space-between;align-items:center;
    font-size:19px;letter-spacing:.32em;color:#8fb6b6;border-bottom:1px solid rgba(255,255,255,.09);padding-bottom:18px}
  .top .d{letter-spacing:.14em;color:#7e959b;font-size:18px}
  h1{margin-top:40px;font-size:74px;line-height:1.22;font-weight:250;letter-spacing:-.025em;color:#f4f8f9}
  h1 .b{background:linear-gradient(96deg,#a9ffe6,#3ad6be 58%,#5eead4);-webkit-background-clip:text;background-clip:text;color:transparent}
  .sub{margin-top:18px;font-size:23px;color:#8aa3a8;letter-spacing:.03em}
  .stack{margin-top:40px}
  .sbar{display:flex;height:74px;border-radius:20px;overflow:hidden;box-shadow:0 18px 44px rgba(0,0,0,.45)}
  .seg{display:flex;flex-direction:column;justify-content:center;align-items:center;
    border-right:2px solid rgba(8,17,20,.55);font-variant-numeric:tabular-nums}
  .seg:last-child{border-right:0}
  .seg b{font-size:30px;font-weight:600;line-height:1}
  .seg i{font-style:normal;font-size:16px;opacity:.82;margin-top:4px;white-space:nowrap}
  .slegend{display:flex;justify-content:space-between;margin-top:14px;font-size:18px;color:#8aa3a8;letter-spacing:.02em}
  .big3{display:grid;grid-template-columns:repeat(3,1fr);gap:0;margin-top:48px;
    border-top:1px solid rgba(255,255,255,.10);border-bottom:1px solid rgba(255,255,255,.10)}
  .b3{padding:40px 0 36px;text-align:left}
  .b3+.b3{border-left:1px solid rgba(255,255,255,.10);padding-left:36px}
  .b3 .l{font-size:22px;color:#8aa3a8;letter-spacing:.1em}
  .b3 .n{margin-top:14px;font-size:92px;font-weight:250;line-height:1;letter-spacing:-.04em;color:#f0f7f7;font-variant-numeric:tabular-nums}
  .b3 .n.warm{color:#ffb38a}
  .b3 .n small{font-size:26px;color:#7e959b;letter-spacing:0}
  .hourlybox{margin-top:46px}
  .hourlybox .t{font-size:21px;letter-spacing:.32em;color:#3ad6be}
  .hourly{display:flex;align-items:flex-end;gap:20px;height:300px;margin-top:18px}
  .h{flex:1;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;gap:8px;height:100%}
  .h .cnt{font-size:28px;color:#dce4e7;font-variant-numeric:tabular-nums}
  .h .bar{width:100%;border-radius:12px 12px 3px 3px;
    background:linear-gradient(180deg,rgba(58,214,190,.82),rgba(58,214,190,.16));box-shadow:0 -2px 28px rgba(58,214,190,.26)}
  .h.hot .bar{background:linear-gradient(180deg,#a9ffe6,rgba(58,214,190,.28));box-shadow:0 -2px 34px rgba(58,214,190,.5)}
  .h .lab2{font-size:18px;color:#6f8087;letter-spacing:.1em}
  .foot{margin-top:auto;padding-top:24px;display:flex;justify-content:space-between;align-items:flex-end;
    font-size:19px;color:#7e959b;letter-spacing:.03em;line-height:1.9}
  .foot b{color:#a8e8dc;font-weight:400}
  .live{display:flex;align-items:center;gap:9px;font-size:16px;letter-spacing:.3em;color:#8fb6b6}
  .live i{width:11px;height:11px;border-radius:50%;background:#3ad6be;box-shadow:0 0 16px #3ad6be}
  </style></head><body>
  <div class="bg"></div><div class="grain"></div>
  <div class="wrap">
    <div class="top"><div>M O L L Y · M E T R I C S</div><div class="d">${d.day} · ${d.weekday}</div></div>
    <h1>${words[0]}，<br><span class="b">${words[1]}</span>。</h1>
    <div class="sub">${d.count} 轮送达（一轮常拆成 2–3 颗气泡）· 今天决定开口 ${d.starts} 次 · 截至 ${d.clock}</div>
    <div class="stack">
      <div class="sbar">${segHtml(d.bucket, d.count)}</div>
      <div class="slegend"><span>最快 ${d.min} 秒</span><span>中位 ${d.p50.toFixed(1)} 秒</span><span>最慢 ${d.max} 秒</span></div>
    </div>
    <div class="big3">
      <div class="b3"><div class="l">降级</div><div class="n">${d.degraded}</div></div>
      <div class="b3"><div class="l">被打断</div><div class="n warm">${d.aborted}</div></div>
      <div class="b3"><div class="l">空返回</div><div class="n warm">${d.modelNull}</div></div>
    </div>
    <div class="hourlybox">
      <div class="t">每 小 时 回 话 量</div>
      <div class="hourly">${barHtml(d.hours)}</div>
    </div>
    <div class="foot">
      <div>主脑 <b>${d.model}</b> · 每 3 小时一报<br>${d.tokens.toLocaleString('en-US')} tokens · 积分池 ${d.spareUsed}/${d.spareCap}</div>
      <div class="live"><i></i>${d.clock}</div>
    </div>
  </div></body></html>`
}

function findEdge() {
  for (const p of EDGE_CANDIDATES) {
    try {
      if (fs.existsSync(p)) return p
    } catch {
      /* ignore */
    }
  }
  return null
}

/** 用无头浏览器把 HTML 截成 2160×2700 的 PNG */
export function render(html, outPng) {
  const edge = findEdge()
  if (!edge) throw new Error('没找到 Edge/Chrome，画不了卡片')
  const outDir = path.dirname(outPng)
  fs.mkdirSync(outDir, { recursive: true })
  const htmlPath = outPng.replace(/\.png$/i, '.html')
  fs.writeFileSync(htmlPath, html, 'utf8')
  const r = spawnSync(
    edge,
    [
      '--headless=new',
      '--disable-gpu',
      '--hide-scrollbars',
      '--no-first-run',
      '--force-device-scale-factor=2',
      '--window-size=1080,1350',
      `--user-data-dir=${path.join(outDir, '.edgeprofile')}`,
      `--screenshot=${outPng}`,
      'file:///' + htmlPath.replace(/\\/g, '/'),
    ],
    { timeout: 60000, stdio: 'ignore' },
  )
  if (r.error) throw r.error
  if (!fs.existsSync(outPng)) throw new Error('截图没有产物')
  return outPng
}

/**
 * 往文件里记一行（用户 m01031：插件 logger 不落地，定时器到底跑没跑只能靠它）。
 * 落在 <dataDir>/../../out/status-card.log，也就是 ${MOLLY_ROOT}\out\status-card.log。
 */
export function logLine(dataDir, msg) {
  try {
    const dir = path.resolve(dataDir, '..', '..', 'out')
    fs.mkdirSync(dir, { recursive: true })
    fs.appendFileSync(path.join(dir, 'status-card.log'), `${new Date().toISOString()} ${msg}\n`, 'utf8')
  } catch {
    /* 记日志失败不算错 */
  }
}

export function loadSettings(dataDir) {
  const file = path.join(dataDir, 'status-card.json')
  const raw = readJson(file) || {}
  return { ...DEFAULT_SETTINGS, ...raw }
}

/**
 * 发一张卡片。
 * @param {{dataDir:string, logger:Function, client:{sendGroupMsg:Function}}} deps
 */
export async function sendCard({ dataDir, logger, client, target = null }) {
  const settings = loadSettings(dataDir)
  if (!settings.enabled) return { ok: false, reason: 'disabled' }
  if (!client?.sendGroupMsg) return { ok: false, reason: 'onebot-not-ready' }
  /*
   * target：口令触发时指定发到哪里（用户 m01173 `#报表`）。
   * 不给就照旧发 status-card.json 里配的那个群。
   */
  const to = target && target.id ? { scene: String(target.scene || 'group'), id: String(target.id) } : null
  if (to?.scene === 'private' && typeof client.sendPrivateMsg !== 'function') {
    return { ok: false, reason: 'onebot-private-unsupported' }
  }

  const data = await collect({ dataDir })
  if (!data.count && !data.aborted && !data.modelNull) {
    logger?.('info', '状态卡片：今天还没有数据，跳过')
    return { ok: false, reason: 'no-data' }
  }
  const stamp = data.clock.replace(':', '')
  const outPng = path.join(settings.outDir, `status-${data.day}-${stamp}.png`)
  render(renderHtml(data), outPng)

  const fileUrl = 'file:///' + outPng.replace(/\\/g, '/')
  const scene = to?.scene || 'group'
  const chatId = to?.id || settings.group
  const res =
    scene === 'private'
      ? await client.sendPrivateMsg(chatId, `[CQ:image,file=${fileUrl}]`)
      : await client.sendGroupMsg(chatId, `[CQ:image,file=${fileUrl}]`)
  logger?.(
    'info',
    `状态卡片已发${scene === 'private' ? '私聊' : '群'} ${chatId}：${data.count} 轮 / ${data.bubbles || 0} 句 → ${outPng}`,
  )
  return { ok: true, png: outPng, messageId: res?.data?.message_id ?? res?.message_id ?? null, data }
}
