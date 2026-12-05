import { collect, renderHtml, render } from '../plugin/dsh-qq-whale/lib/status-card.js'

const dataDir = 'G:\\Molly\\data\\qq-whale'
const data = await collect({ dataDir })
console.log(JSON.stringify(data, null, 2))
const png = render(renderHtml(data), 'G:\\Molly\\out\\cards\\status-test.png')
console.log('PNG:', png)
