#!/usr/bin/env node
/**
 * 茉莉日报卡片 —— 取数 + 渲染（暂不发送）
 *
 * 用法：
 *   node daily-card.mjs --variant b --out ${MOLLY_ROOT}\out\cards\daily.png
 *   node daily-card.mjs --json          # 只打印取到的数据，不渲染
 *
 * 数据来源（全部本地，不调模型、不花钱）：
 *   - http://127.0.0.1:19392/api/overview   控制台后端（模型/群/记忆/表情/budget/metrics）
 *   - <dataDir>/metrics.json              回复延迟样本（replyDurations）
 *
 * TODO（等版式定稿）：接 OneBot send_group_msg 发到 GROUP_ID，并注册每日定时。
 */
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

import { detectDataDirFromProfiles, defaultDataDir } from './resolve-paths.mjs';

// 数据目录：环境变量 > DSH profile 里配的 dataDir > 插件默认（不再写死作者机的盘符）
const DATA_DIR = process.env.MOLLY_DATA_DIR || detectDataDirFromProfiles() || defaultDataDir();
const BASE_DIR = path.dirname(path.dirname(DATA_DIR)); // <根>/data/qq-whale → <根>
const CONSOLE_OVERVIEW = 'http://127.0.0.1:19392/api/overview';
const EDGE = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe';
const GROUP_ID = '666666666';

const args = process.argv.slice(2);
const argOf = (k, d) => { const i = args.indexOf('--' + k); return i >= 0 ? args[i + 1] : d; };
const VARIANT = argOf('variant', 'b');
const ONLY_JSON = args.includes('--json');
const OUT = argOf('out', path.join(BASE_DIR, 'out', 'cards', `daily-${new Date().toISOString().slice(0, 10)}.png`));

const num = (v) => (typeof v === 'number' && isFinite(v) ? v : 0);
const pct = (arr, p) => {
  if (!arr.length) return 0;
  const s = [...arr].sort((a, b) => a - b);
  const i = Math.min(s.length - 1, Math.max(0, Math.round((p / 100) * (s.length - 1))));
  return s[i];
};

async function getOverview() {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), 8000);
  try {
    const r = await fetch(CONSOLE_OVERVIEW, { signal: ctl.signal });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    return await r.json();
  } finally { clearTimeout(t); }
}

function readMetrics() {
  const f = path.join(DATA_DIR, 'metrics.json');
  try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return {}; }
}

function todayBudget() {
  const f = path.join(DATA_DIR, 'budget.json');
  try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return {}; }
}

function readTrace() {
  const d = new Date();
  const f = path.join(DATA_DIR, 'trace', `replies-${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}.jsonl`);
  try {
    return fs.readFileSync(f, 'utf8').trim().split(/\r?\n/).map((l) => { try { return JSON.parse(l); } catch { return null; } }).filter(Boolean);
  } catch { return []; }
}

export async function collect() {
  const ov = await getOverview();
  const p = ov.plugin || {};
  const m = p.metrics || {};
  const met = readMetrics();
  const bud = todayBudget();
  // 真值来源：trace 里 stage=delivered 的记录（每条带 ms / degraded / parts）
  const trace = readTrace();
  const delivered = trace.filter((r) => r.stage === 'delivered' && num(r.ms) > 0);
  const durations = delivered.map((r) => num(r.ms)).sort((a, b) => a - b);
  const convs = Array.isArray(met.conversations) ? met.conversations : [];
  const bot = p.bot || {};
  const st = {
    date: new Date().toLocaleDateString('zh-CN', { year: 'numeric', month: '2-digit', day: '2-digit' }).replace(/\//g, '.'),
    weekday: ['星期日','星期一','星期二','星期三','星期四','星期五','星期六'][new Date().getDay()],
    model: p.model || met.model || '—',
    backend: bot.backend || 'snowluma',
    replies: delivered.length || num(bud.calls) || num(m.messages),
    tokens: num(bud.tokens) || num(bud.totalTokens),
    avg: durations.length ? durations.reduce((a, b) => a + b, 0) / durations.length / 1000 : num(m.avgReplySeconds),
    p50: durations.length ? pct(durations, 50) / 1000 : 0,
    p90: durations.length ? pct(durations, 90) / 1000 : 0,
    max: durations.length ? durations[durations.length - 1] / 1000 : 0,
    slow30: durations.filter((x) => x >= 30000).length,
    samples: durations.length,
    aborted: trace.filter((r) => r.stage === 'aborted').length,
    modelNull: trace.filter((r) => r.stage === 'model-null').length,
    degraded: delivered.filter((r) => r.degraded).length,
    spareUsed: num(p.spare && p.spare.used),
    spareCap: num(p.spare && p.spare.cap) || 500,
    memory: num(p.memory && p.memory.count),
    stickers: num(p.stickers && p.stickers.count),
    groups: convs.filter(c => String(c).startsWith('group:')).length,
    totalMessages: num(m.messages),
    conversations: convs.length || num(m.conversations),
    online: bot.online !== false && !!p.reachable,
    degradedModel: p.degradedModel || 'deepseek-v4-pro',
    spareModel: p.spareModel || 'deepseek-v4.1-flash',
    updatedAt: new Date().toLocaleTimeString('zh-CN', { hour12: false, hour: '2-digit', minute: '2-digit' }),
  };
  if (!st.groups) st.groups = num(m.groupCount);
  if (!st.memory) st.memory = num(p.memoryCount);
  return st;
}

const fmt = (n) => Math.round(n).toLocaleString('en-US');
const one = (n) => (Math.round(n * 10) / 10).toFixed(1);

const CSS_COMMON = `
  *{margin:0;padding:0;box-sizing:border-box;-webkit-font-smoothing:antialiased}
  html,body{width:1080px;height:1350px;overflow:hidden}
  .grain{position:absolute;inset:-10%;pointer-events:none;mix-blend-mode:overlay;opacity:.06;
    background-image:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='180' height='180'><filter id='n'><feTurbulence type='fractalNoise' baseFrequency='0.85' numOctaves='3' stitchTiles='stitch'/></filter><rect width='180' height='180' filter='url(%23n)'/></svg>");}
  .wrap{position:relative;height:100%;padding:84px 80px 76px;display:flex;flex-direction:column}
  .foot{margin-top:auto;padding-top:36px;display:flex;justify-content:space-between;align-items:flex-end}
`;

function htmlB(s) {
  return `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><style>
  ${CSS_COMMON}
  body{font-family:"Microsoft YaHei","Segoe UI",sans-serif;color:#1c2029;position:relative;
    background:radial-gradient(760px 600px at 84% -8%,#efe6da 0%,transparent 60%),
      radial-gradient(700px 560px at -6% 102%,#e7e9ee 0%,transparent 58%),
      linear-gradient(172deg,#fbfaf7 0%,#f4f2ed 52%,#ecebe6 100%)}
  .grain{opacity:.05;mix-blend-mode:multiply}
  .top{display:flex;justify-content:space-between;align-items:baseline;padding-bottom:22px;border-bottom:1px solid rgba(28,32,41,.13)}
  .brand{font-size:18px;letter-spacing:.44em;color:#4a4f59}
  .date{font-size:15px;letter-spacing:.18em;color:#8d919b;font-variant-numeric:tabular-nums}
  h1{margin-top:56px;font-size:66px;line-height:1.2;font-weight:300;letter-spacing:-.02em;color:#1c2029}
  h1 b{font-weight:700}
  .sub{margin-top:20px;font-size:20px;color:#6b7079;letter-spacing:.03em;line-height:1.75}
  .glass{margin-top:46px;border-radius:30px;padding:10px;
    background:linear-gradient(160deg,rgba(255,255,255,.86),rgba(255,255,255,.62));
    border:1px solid rgba(255,255,255,.9);backdrop-filter:blur(24px) saturate(120%);
    -webkit-backdrop-filter:blur(24px) saturate(120%);
    box-shadow:0 26px 60px rgba(40,38,32,.13),inset 0 1px 0 rgba(255,255,255,.95)}
  .grid{display:grid;grid-template-columns:1fr 1fr}
  .cell{padding:32px 34px 28px}
  .cell:nth-child(1),.cell:nth-child(2){border-bottom:1px solid rgba(28,32,41,.09)}
  .cell:nth-child(odd){border-right:1px solid rgba(28,32,41,.09)}
  .k{font-size:16px;letter-spacing:.18em;color:#8d919b}
  .v{margin-top:14px;font-size:58px;font-weight:300;letter-spacing:-.03em;font-variant-numeric:tabular-nums}
  .v u{font-size:22px;text-decoration:none;color:#8d919b;margin-left:8px}
  .n{margin-top:12px;font-size:16px;color:#6b7079}
  .rate{margin-top:26px}
  .bar{height:6px;border-radius:99px;background:rgba(28,32,41,.10);overflow:hidden;margin-top:10px}
  .bar i{display:block;height:100%;border-radius:99px;background:linear-gradient(90deg,#9fb6c4,#6d8ea3)}
  .rows{margin-top:34px}
  .row{display:flex;justify-content:space-between;align-items:baseline;padding:24px 4px;border-bottom:1px solid rgba(28,32,41,.11)}
  .row .rk{font-size:20px;color:#6b7079;letter-spacing:.04em}
  .row .rv{font-size:26px;color:#1c2029;font-variant-numeric:tabular-nums}
  .row .rv small{font-size:16px;color:#8d919b;margin-left:12px}
  .foot .m{font-size:15px;color:#8d919b;letter-spacing:.05em;line-height:1.9}
  .foot .badge{font-size:13px;letter-spacing:.22em;color:#4a4f59;border:1px solid rgba(28,32,41,.2);border-radius:999px;padding:10px 20px}
  </style></head><body><div class="grain"></div><div class="wrap">
  <div class="top"><div class="brand">M O L L Y</div><div class="date">${s.date} · ${s.weekday}</div></div>
  <h1>今天，她说了 <b>${fmt(s.replies)}</b> 次话。</h1>
  <div class="sub">${fmt(s.tokens)} tokens 流过去，平均 ${one(s.avg)} 秒一条；其中 ${s.slow30} 条超过半分钟。</div>
  <div class="glass"><div class="grid">
    <div class="cell"><div class="k">中位响应</div><div class="v">${one(s.p50)}<u>s</u></div><div class="n">一半的回复比这更快</div></div>
    <div class="cell"><div class="k">慢速长尾</div><div class="v">${one(s.p90)}<u>s</u></div><div class="n">p90 · 最长 ${Math.round(s.max)} 秒</div></div>
    <div class="cell"><div class="k">降级次数</div><div class="v">${s.degraded}</div><div class="n">主脑一次没被打下去</div></div>
    <div class="cell"><div class="k">备用脑</div><div class="v">${s.spareUsed}<u>/ ${s.spareCap}</u></div><div class="n">积分池动用情况</div></div>
  </div></div>
  <div class="rate"><div class="k">备用脑积分池动用 ${Math.round((s.spareUsed / Math.max(1, s.spareCap)) * 100)}%</div>
    <div class="bar"><i style="width:${Math.min(100, Math.round((s.spareUsed / Math.max(1, s.spareCap)) * 100) + 2)}%"></i></div></div>
  <div class="rows">
    <div class="row"><div class="rk">超过半分钟的回复</div><div class="rv">${s.slow30}<small>/ ${s.samples} 条</small></div></div>
    <div class="row"><div class="rk">被打断 / 空返回</div><div class="rv">${s.aborted} / ${s.modelNull}</div></div>
    <div class="row"><div class="rk">记忆 · 表情 · 在聊群 · 累计消息</div><div class="rv">${fmt(s.memory)} · ${fmt(s.stickers)} · ${s.groups} · ${fmt(s.totalMessages)}</div></div>
  </div>
  <div class="foot"><div class="m">主脑 ${s.model}<br>降级链 ${s.degradedModel} → ${s.spareModel} · 数据截至 ${s.updatedAt}</div>
    <div class="badge">${s.online ? 'ALL SYSTEMS NOMINAL' : 'DEGRADED'}</div></div>
  </div></body></html>`;
}

function htmlC(s) {
  return `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><style>
  ${CSS_COMMON}
  body{font-family:"Microsoft YaHei","Segoe UI",sans-serif;color:#f3ead9;position:relative;
    background:radial-gradient(720px 600px at 90% -10%,#5c3a2c 0%,transparent 60%),
      radial-gradient(700px 560px at -8% 96%,#3b2a3e 0%,transparent 56%),
      radial-gradient(900px 700px at 60% 108%,rgba(201,151,63,.18) 0%,transparent 62%),
      linear-gradient(168deg,#241d1a 0%,#1d1917 46%,#151110 100%)}
  .grain{opacity:.07}
  .rail{position:absolute;left:34px;top:0;bottom:0;display:flex;align-items:center}
  .rail span{writing-mode:vertical-rl;font-size:13px;letter-spacing:.5em;color:rgba(243,234,217,.28)}
  .wrap{padding-left:118px;padding-right:76px}
  .top{display:flex;justify-content:space-between;align-items:baseline;padding-bottom:22px;border-bottom:1px solid rgba(201,151,63,.28)}
  .brand{font-size:17px;letter-spacing:.36em;color:#c9973f}
  .date{font-size:15px;letter-spacing:.18em;color:rgba(243,234,217,.52);font-variant-numeric:tabular-nums}
  h1{margin-top:50px;font-size:64px;line-height:1.28;font-weight:300;letter-spacing:-.02em;color:#f7f1e6}
  h1 b{font-weight:400;color:#e8b968}
  .sub{margin-top:18px;font-size:19px;color:rgba(243,234,217,.6);letter-spacing:.03em;line-height:1.75}
  .glass{margin-top:42px;border-radius:30px;padding:34px 36px 30px;
    background:linear-gradient(160deg,rgba(255,255,255,.075),rgba(255,255,255,.03));
    border:1px solid rgba(232,185,104,.22);backdrop-filter:blur(26px) saturate(140%);
    -webkit-backdrop-filter:blur(26px) saturate(140%);
    box-shadow:0 30px 70px rgba(0,0,0,.5),inset 0 1px 0 rgba(255,255,255,.12)}
  .glass .hd{display:flex;justify-content:space-between;align-items:baseline;padding-bottom:20px;border-bottom:1px solid rgba(232,185,104,.2)}
  .hd .t{font-size:15px;letter-spacing:.3em;color:#c9973f}
  .hd .s{font-size:14px;letter-spacing:.14em;color:rgba(243,234,217,.45)}
  .dist{margin-top:24px}
  .d{display:flex;align-items:center;gap:18px;margin-top:14px}
  .d .kb{width:46px;font-size:15px;color:rgba(243,234,217,.6);letter-spacing:.06em}
  .d .tr{flex:1;height:10px;border-radius:99px;background:rgba(243,234,217,.09);overflow:hidden}
  .d .tr i{display:block;height:100%;border-radius:99px;background:linear-gradient(90deg,#c9973f,#e8b968)}
  .d .vv{width:92px;text-align:right;font-size:19px;font-variant-numeric:tabular-nums;color:#f7f1e6}
  .rows{margin-top:26px}
  .row{display:flex;justify-content:space-between;align-items:baseline;padding:20px 2px;border-bottom:1px solid rgba(243,234,217,.1)}
  .row .k{font-size:18px;color:rgba(243,234,217,.62);letter-spacing:.05em}
  .row .v{font-size:23px;color:#f7f1e6;font-variant-numeric:tabular-nums}
  .row .v small{font-size:15px;color:rgba(243,234,217,.5);margin-left:12px}
  .foot .m{font-size:15px;color:rgba(243,234,217,.5);letter-spacing:.04em;line-height:1.9}
  .seal{width:96px;height:96px;border-radius:50%;border:1px solid rgba(232,185,104,.6);
    display:flex;flex-direction:column;align-items:center;justify-content:center;gap:2px}
  .seal b{font-size:15px;letter-spacing:.1em;color:#e8b968;font-weight:400}
  .seal span{font-size:11px;letter-spacing:.18em;color:rgba(243,234,217,.45)}
  </style></head><body><div class="grain"></div>
  <div class="rail"><span>D A I L Y &nbsp; 2 0 2 6</span></div>
  <div class="wrap">
  <div class="top"><div class="brand">M O L L Y</div><div class="date">${s.date} · ${s.weekday}</div></div>
  <h1>她今天说了 <b>${fmt(s.replies)}</b> 次话，<br>其中 ${s.slow30} 次慢过半分钟。</h1>
  <div class="sub">主脑全程在线，一次都没降级；共 ${fmt(s.tokens)} tokens，平均 ${one(s.avg)} 秒一条。</div>
  <div class="glass">
    <div class="hd"><div class="t">响 应 分 布</div><div class="s">样本 ${s.samples} 条</div></div>
    <div class="dist">
      <div class="d"><div class="kb">p50</div><div class="tr"><i style="width:${Math.max(2, Math.round(s.p50 / Math.max(1, s.max) * 100))}%"></i></div><div class="vv">${one(s.p50)}s</div></div>
      <div class="d"><div class="kb">p90</div><div class="tr"><i style="width:${Math.max(2, Math.round(s.p90 / Math.max(1, s.max) * 100))}%"></i></div><div class="vv">${one(s.p90)}s</div></div>
      <div class="d"><div class="kb">max</div><div class="tr"><i style="width:100%"></i></div><div class="vv">${Math.round(s.max)}s</div></div>
    </div>
    <div class="rows">
      <div class="row"><div class="k">降级次数</div><div class="v">${s.degraded}</div></div>
      <div class="row"><div class="k">备用脑</div><div class="v">${s.spareUsed}<small>/ ${s.spareCap}</small></div></div>
      <div class="row"><div class="k">记忆 / 表情</div><div class="v">${fmt(s.memory)} / ${fmt(s.stickers)}</div></div>
      <div class="row"><div class="k">在聊的群 / 累计消息</div><div class="v">${s.groups} / ${fmt(s.totalMessages)}</div></div>
    </div>
  </div>
  <div class="foot"><div class="m">主脑 ${s.model}<br>降级链 ${s.degradedModel} → ${s.spareModel} · 数据截至 ${s.updatedAt}</div>
    <div class="seal"><b>MOLLY</b><span>${s.online ? 'O K' : 'E R R'}</span></div></div>
  </div></body></html>`;
}

const RENDERERS = { b: htmlB, c: htmlC };

function render(html, out) {
  const tmp = path.join(path.dirname(out), `.daily-card-${VARIANT}.html`);
  fs.writeFileSync(tmp, html, 'utf8');
  execFileSync(EDGE, [
    '--headless=new', '--disable-gpu', '--hide-scrollbars', '--no-first-run',
    '--force-device-scale-factor=2', '--window-size=1080,1350',
    '--user-data-dir=${MOLLY_ROOT}\\out\\cards\\.edgeprofile',
    '--screenshot=' + out, 'file:///' + tmp.replace(/\\/g, '/'),
  ], { stdio: 'ignore', timeout: 60000 });
  return out;
}

async function main() {
  const stats = await collect();
  if (ONLY_JSON) { console.log(JSON.stringify(stats, null, 2)); return; }
  const build = RENDERERS[VARIANT];
  if (!build) throw new Error('未知版式: ' + VARIANT + '（可选 b / c）');
  fs.mkdirSync(path.dirname(OUT), { recursive: true });
  const png = render(build(stats), OUT);
  console.log(JSON.stringify({ ok: true, png, group: GROUP_ID, stats }, null, 2));
}

main().catch((e) => { console.error('ERROR', e.message); process.exit(1); });
