// ego-guard.mjs — 自动化浏览器（ego）的「被关两次就静默等审批」守卫
//
// 背景：DSH 的 ego 浏览器默认 windowed（headless:false），任何会话一用浏览器工具
// 就会把那个 Edge 窗口翻出来；用户在做别的事时会被反复打断。
// 约定：同一个实例在 10 分钟内被外部关掉 2 次 → 判定「你在拒绝」，进入 blocked：
//   1) 之后任何新实例起来，下一轮 tick 直接掐掉（静默，不再弹窗）；
//   2) 给主人 QQ 私聊发一条审批请求；
//   3) 主人在 QQ 回「1」或在控制台点「恢复」才解封。
//
// 用法：
//   node tools/ego-guard.mjs            # 跑一次 tick（watchdog 每分钟调这个）
//   node tools/ego-guard.mjs --status   # 只打印状态
//   node tools/ego-guard.mjs --allow    # 解封（等价于控制台「恢复」）
//   node tools/ego-guard.mjs --block    # 手动暂停
//
// 作为模块：
//   import { egoTick, egoSnapshot, allowEgo, blockEgo } from './ego-guard.mjs'
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import { execFileSync } from 'node:child_process'

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')), '..')
const OUT = path.join(ROOT, 'out')
const STATE_FILE = path.join(OUT, 'ego-consent.json')
const LOG_FILE = path.join(OUT, 'ego-guard.log')
const BROWSER_JSON = process.env.MOLLY_EGO_BROWSER_JSON
  || path.join(process.env.LOCALAPPDATA || path.join(os.homedir(), 'AppData', 'Local'), 'ego-lite-linux', 'browser.json')

const WINDOW_MS = 10 * 60 * 1000   // 关闭计数窗口：10 分钟
const SHORT_MS = 3 * 60 * 1000     // 只统计「活了不到 3 分钟就被关」的实例，避免把空闲自动关停算成用户拒绝
const THRESHOLD = 2                // 窗口内被关 2 次 → 停用
const OWNER = process.env.MOLLY_OWNER_UIN || '222222222'

function readJson(p, fb) {
  try { return JSON.parse(fs.readFileSync(p, 'utf8')) } catch { return fb }
}
function writeJson(p, data) {
  try {
    fs.mkdirSync(path.dirname(p), { recursive: true })
    fs.writeFileSync(p, JSON.stringify(data, null, 2))
    return true
  } catch { return false }
}
function stamp(d = new Date()) {
  const p = (n) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`
}
function log(...a) {
  const line = `${stamp()} ${a.join(' ')}`
  try { fs.mkdirSync(OUT, { recursive: true }); fs.appendFileSync(LOG_FILE, line + '\n') } catch { /* ignore */ }
  return line
}
function alive(pid) {
  if (!pid) return false
  try { process.kill(pid, 0); return true } catch { return false }
}
function readBrowser() {
  const j = readJson(BROWSER_JSON, null)
  if (!j || typeof j.pid !== 'number') return { pid: 0, headless: null }
  return { pid: j.pid, headless: j.headless === true, profileDir: j.profileDir || '' }
}
function killPid(pid) {
  try {
    execFileSync('taskkill', ['/PID', String(pid), '/T', '/F'], { stdio: 'ignore', timeout: 10000 })
    return true
  } catch { return false }
}

const DEFAULT_STATE = {
  blocked: false,
  closes: [],        // 最近关闭时刻（ms）
  killed: [],        // 本守卫亲手掐掉的 pid（避免自己掐的算成用户关的）
  pid: 0,            // 上一轮看到的浏览器 pid
  firstSeenAt: 0,    // 该 pid 首次出现时刻
  notifiedAt: 0,     // 最近一次审批通知时刻
  lastActionAt: 0,
}

export function readEgoState() {
  return { ...DEFAULT_STATE, ...(readJson(STATE_FILE, {}) || {}) }
}
function saveState(st) {
  st.closes = (st.closes || []).slice(-20)
  st.killed = (st.killed || []).slice(-20)
  writeJson(STATE_FILE, st)
}

async function notifyOwner(reason) {
  try {
    const { sendPrivateText } = await import('./qq-say.mjs')
    const text = [
      '主人，自动化浏览器被你连续关了两次，我先把它静默停用了（不会再弹窗）。',
      '',
      '要恢复就回我一句「1」，或者在 Molly 控制台点「恢复浏览器」。',
      `（原因：${reason}）`,
    ].join('\n')
    const r = await sendPrivateText(OWNER, text)
    return Boolean(r && (r.status === 'ok' || r.retcode === 0))
  } catch (e) {
    log('NOTIFY_FAIL', e?.message || e)
    return false
  }
}

// 主人回「1」/「恢复」就解封：读最近 5 条私聊，只看通知之后的消息
async function checkApproval(st) {
  if (!st.notifiedAt) return false
  try {
    const { onebotCall } = await import('./qq-say.mjs')
    const r = await onebotCall('get_friend_msg_history', { user_id: Number(OWNER), count: 5 }, { timeoutMs: 6000 })
    const list = r?.data?.messages || r?.messages || []
    for (const m of list) {
      const ts = Number(m.time || 0) * 1000
      const raw = String(m.raw_message || m.message || '').trim()
      if (ts && ts < st.notifiedAt) continue
      if (/^(1|恢复|恢复浏览器|允许)$/.test(raw)) return true
    }
  } catch (e) {
    log('APPROVAL_CHECK_FAIL', e?.message || e)
  }
  return false
}

export async function egoTick() {
  const st = readEgoState()
  const b = readBrowser()
  const now = Date.now()

  // 1) 窗口内关闭计数
  st.closes = (st.closes || []).filter((t) => now - t < WINDOW_MS)

  // 2) 上一轮的 pid 消失了 → 判断是不是用户关的
  if (st.pid && st.pid !== b.pid) {
    const died = !alive(st.pid)
    const byUs = (st.killed || []).includes(st.pid)
    const shortLived = st.firstSeenAt && now - st.firstSeenAt <= SHORT_MS
    if (died && !byUs && shortLived) {
      st.closes.push(now)
      log(`检测到浏览器被关：pid ${st.pid}（存活 ${Math.round((now - st.firstSeenAt) / 1000)}s），窗口内第 ${st.closes.length} 次`)
    }
  }

  // 3) 记录新实例
  if (b.pid && b.pid !== st.pid) {
    st.pid = b.pid
    st.firstSeenAt = now
    log(`看到新实例 pid ${b.pid}${b.headless ? '（headless）' : '（有窗口）'}`)
  }

  // 4) 达标 → 停用 + 通知一次
  if (!st.blocked && st.closes.length >= THRESHOLD) {
    st.blocked = true
    st.lastActionAt = now
    st.notifiedAt = now
    log(`10 分钟内被关 ${st.closes.length} 次 → 进入 blocked，静默等待审批`)
    await notifyOwner(`10 分钟内被关 ${st.closes.length} 次`)
  }

  // 5) blocked 状态下掐掉新实例
  if (st.blocked && b.pid && alive(b.pid)) {
    const ok = killPid(b.pid)
    if (ok) {
      st.killed = [...(st.killed || []), b.pid]
      log(`blocked：已掐掉 pid ${b.pid}`)
    }
  }

  // 6) blocked 状态下看主人有没有回「1」
  if (st.blocked && st.notifiedAt) {
    const approved = await checkApproval(st)
    if (approved) {
      st.blocked = false
      st.closes = []
      st.notifiedAt = 0
      st.lastActionAt = now
      log('主人在 QQ 回了「1」→ 解封')
    }
  }

  saveState(st)
  return egoSnapshot(st, b)
}

export function egoSnapshot(state, browser) {
  const st = state || readEgoState()
  const b = browser || readBrowser()
  return {
    blocked: Boolean(st.blocked),
    running: Boolean(b.pid && alive(b.pid)),
    pid: b.pid || 0,
    headless: b.headless,
    closesInWindow: (st.closes || []).filter((t) => Date.now() - t < WINDOW_MS).length,
    threshold: THRESHOLD,
    notifiedAt: st.notifiedAt || 0,
    lastActionAt: st.lastActionAt || 0,
    stateFile: STATE_FILE,
  }
}

export function allowEgo() {
  const st = readEgoState()
  st.blocked = false
  st.closes = []
  st.notifiedAt = 0
  st.lastActionAt = Date.now()
  saveState(st)
  log('手动解封（allow）')
  return egoSnapshot(st)
}

export function blockEgo() {
  const st = readEgoState()
  st.blocked = true
  st.lastActionAt = Date.now()
  saveState(st)
  log('手动停用（block）')
  return egoSnapshot(st)
}

// ── CLI ────────────────────────────────────────────────────────────────────
const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1'))
if (isMain) {
  const arg = process.argv[2] || ''
  if (arg === '--status') {
    console.log(JSON.stringify(egoSnapshot(), null, 2))
  } else if (arg === '--allow') {
    console.log(JSON.stringify(allowEgo(), null, 2))
  } else if (arg === '--block') {
    console.log(JSON.stringify(blockEgo(), null, 2))
  } else {
    egoTick().then((s) => console.log(JSON.stringify(s, null, 2))).catch((e) => { console.error(e); process.exit(1) })
  }
}
