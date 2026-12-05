/**
 * `#报表` 口令的离线自测（用户 m01173）。
 *
 * 只测「触发与分支」：谁发算数、群里谁不能发、有没有节流、菜单里有没有这条。
 * 真出图/真发消息在 status-card 那条链路上，不在这个脚本的职责里。
 *
 * 跑法：node tools/test-hash-card.mjs
 */
import { createHashHandler, parseHashCommand, menuText } from '../plugin/dsh-qq-whale/lib/hash-commands.js'

let pass = 0
let fail = 0
function ok(name, cond, extra = '') {
  if (cond) {
    pass++
    console.log(`  ✓ ${name}`)
  } else {
    fail++
    console.log(`  ✗ ${name}${extra ? ` — ${extra}` : ''}`)
  }
}

const CONFIG = { enabled: true, ownerUin: '222222222', approverUins: ['333333333'], selfId: '111111111' }
const GROUP = '666666666'

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

function ev({ scene, uid, text, group = GROUP }) {
  const e = {
    post_type: 'message',
    message_type: scene,
    user_id: String(uid),
    message: [{ type: 'text', data: { text } }],
  }
  if (scene === 'group') e.group_id = group
  return e
}

async function main() {
  console.log('\n[1] 解析')
  ok('#报表 → card', parseHashCommand('#报表').cmd === 'card')
  ok('#状态卡 → card', parseHashCommand('#状态卡').cmd === 'card')
  ok('#report → card', parseHashCommand('#report').cmd === 'card')
  ok('带空格 "# 报表" → menu（整条以 # 开头、正文是「报表」）', parseHashCommand('# 报表').cmd === 'card')
  ok('#报表 后面带话也算卡（rest 不参与判断）', parseHashCommand('#报表 今天').cmd === 'card')

  console.log('\n[2] 菜单')
  const menu = menuText()
  ok('菜单里有 #报表', menu.includes('#报表'))
  ok('菜单说明了群里只有主人能触发', menu.includes('只有主人') || menu.includes('管理员'))

  console.log('\n[3] 私聊主人')
  {
    const cards = []
    const sent = []
    const h = createHashHandler({
      config: CONFIG,
      onCard: async ({ scene, id }) => {
        cards.push(`${scene}:${id}`)
        return { ok: true, png: 'x.png' }
      },
      send: async (m) => sent.push(m),
      getEnv: () => ({ state: { link: 'online' } }),
    })
    const handled = h.handle(ev({ scene: 'private', uid: CONFIG.ownerUin, text: '#报表' }))
    await sleep(30)
    ok('被吃掉（不进模型）', handled === true)
    ok('onCard 收到 private:owner', cards[0] === `private:${CONFIG.ownerUin}`, cards[0])
    ok('成功时不发兜底文字', sent.length === 0, JSON.stringify(sent))
  }

  console.log('\n[4] 节流（20 秒内第二次不出图）')
  {
    const cards = []
    const h = createHashHandler({
      config: CONFIG,
      onCard: async ({ scene, id }) => {
        cards.push(id)
        return { ok: true, png: 'x.png' }
      },
      send: async () => {},
      getEnv: () => ({}),
    })
    h.handle(ev({ scene: 'private', uid: CONFIG.ownerUin, text: '#报表' }))
    h.handle(ev({ scene: 'private', uid: CONFIG.ownerUin, text: '#报表' }))
    await sleep(30)
    ok('只画了一张', cards.length === 1, `实际 ${cards.length}`)
  }

  console.log('\n[5] 群聊权限')
  {
    const cards = []
    const h = createHashHandler({
      config: CONFIG,
      onCard: async ({ scene, id }) => {
        cards.push(`${scene}:${id}`)
        return { ok: true, png: 'x.png' }
      },
      send: async () => {},
      getEnv: () => ({}),
    })
    const handledGuest = h.handle(ev({ scene: 'group', uid: '10001', text: '#报表' }))
    await sleep(30)
    ok('群友发 #报表 不拦（当普通聊天）', handledGuest === false)
    ok('群友没有触发卡片', cards.length === 0)

    const handledOwner = h.handle(ev({ scene: 'group', uid: CONFIG.ownerUin, text: '#报表' }))
    await sleep(30)
    ok('主人群发被吃掉', handledOwner === true)
    ok('卡片发到群', cards[0] === `group:${GROUP}`, cards[0])
  }

  console.log('\n[6] 出图失败要回人话')
  {
    const sent = []
    const h = createHashHandler({
      config: CONFIG,
      onCard: async () => ({ ok: false, reason: 'no-data' }),
      send: async (m) => sent.push(m.text),
      getEnv: () => ({}),
    })
    h.handle(ev({ scene: 'private', uid: CONFIG.ownerUin, text: '#报表' }))
    await sleep(30)
    ok('回了兜底文案', sent.length === 1 && sent[0].includes('今天还没有数据'), JSON.stringify(sent))
  }

  console.log('\n[7] 其它 # 命令没被带坏')
  {
    const sent = []
    const h = createHashHandler({
      config: CONFIG,
      onCard: async () => ({ ok: true }),
      send: async (m) => sent.push(m.text),
      getEnv: () => ({ state: { link: 'online' } }),
    })
    h.handle(ev({ scene: 'private', uid: CONFIG.ownerUin, text: '#菜单' }))
    await sleep(30)
    ok('#菜单 仍然回菜单', sent.length === 1 && sent[0].includes('# 命令菜单'), JSON.stringify(sent))
  }

  console.log('\n[8] 群里 #菜单 / @我 #菜单（用户 m01272）')
  {
    const sent = []
    const h = createHashHandler({
      config: CONFIG,
      onCard: async () => ({ ok: true }),
      send: async (m) => sent.push(m.text),
      getEnv: () => ({ state: { link: 'online' } }),
    })
    /* 群友发纯文本 # 或 #菜单 → 回群里那份菜单 */
    const g1 = h.handle(ev({ scene: 'group', uid: '10001', text: '#菜单' }))
    await sleep(20)
    ok('群友 #菜单 被吃掉（不再漏给模型）', g1 === true)
    ok('回的是群里版菜单', sent.length === 1 && sent[0].includes('群里能用'), String(sent[0]).slice(0, 30))
    ok('群里版菜单指向 #报表 和 @我 #', sent[0].includes('#报表') && sent[0].includes('@我 #'))

    /* 同群 30 秒内再发一次 → 静默节流 */
    const g2 = h.handle(ev({ scene: 'group', uid: '10001', text: '#' }))
    ok('30 秒内第二次静默', g2 === true && sent.length === 1, `sent=${sent.length}`)
  }

  console.log('\n[9] 先 @我 再打命令')
  {
    const sent = []
    const cards = []
    const h = createHashHandler({
      config: CONFIG,
      onCard: async ({ scene, id }) => {
        cards.push(`${scene}:${id}`)
        return { ok: true }
      },
      send: async (m) => sent.push(m.text),
      getEnv: () => ({ state: { link: 'online' } }),
    })
    const evAt = (text) => ({
      post_type: 'message',
      message_type: 'group',
      group_id: GROUP,
      user_id: CONFIG.ownerUin,
      message: [
        { type: 'at', data: { qq: CONFIG.selfId } },
        { type: 'text', data: { text } },
      ],
    })

    const a1 = h.handle(evAt(' #菜单'))
    await sleep(20)
    ok('@我 #菜单 → 群里版菜单', a1 === true && sent.some((t) => t.includes('群里能用')), JSON.stringify(sent).slice(0, 60))

    const a2 = h.handle(evAt(' #报表'))
    await sleep(30)
    ok('@我 #报表 → 出卡片', a2 === true && cards.length === 1, JSON.stringify(cards))

    /* @我 # 剥完是空：要留给玩具菜单（groupfun），不能被这里吃掉 */
    const a3 = h.handle(evAt(' #'))
    ok('@我 #（空命令）不吃掉 → 玩具菜单老入口还在', a3 === false)

    /* @我 #抽奖 这种未知命令也不能吃掉 */
    const a4 = h.handle(evAt(' #抽奖'))
    ok('@我 #抽奖 不吃掉', a4 === false)
  }

  console.log(`\n结果：${pass} passed, ${fail} failed`)
  return fail === 0 ? 0 : 1
}

main().then((code) => process.exit(code))
