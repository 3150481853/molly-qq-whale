import { collect, renderHtml, render } from '../plugin/dsh-qq-whale/lib/status-card.js'

const dataDir = '${MOLLY_ROOT}\\data\\qq-whale'
const data = await collect({ dataDir })
console.log(JSON.stringify(data, null, 2))
const png = render(renderHtml(data), '${MOLLY_ROOT}\\out\\cards\\status-test.png')
console.log('PNG:', png)
