// The pictures in the readmes and on the plugin page: node test/pictures.mjs <folder>
// Orca's side comes from a separate, hidden Orca, the plugin's side is drawn by its own code and laid where it would be. Your
// screen is not touched. Needs Google Chrome to put them together.
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { buildHelper, clearTrial, sleep, start } from './orca.mjs'

const out = path.resolve(process.argv[2]), W = 1280, H = 800
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
const TEXT = {
  en: { one: ['The search page now loads in 0.8 s instead of 2.4 s.', 'Measured on which machine?', 'Note - Measured on which machine?.md'], two: ['A failed request is tried again.', 'How many times? Please say it in the settings page too.', 'Note - How many times? Please say it i….md'], more: 'The rest is fine, go ahead.' },
  zh: { one: ['搜索页从 2.4 秒降到 0.8 秒。', '是哪台机器上量的？', '批注 是哪台机器上量的？.md'], two: ['请求失败会再试。', '试几次？设置页里也写清楚。', '批注 试几次？设置页里也写清楚。.md'], more: '其他没问题，接着做吧。' }
}
fs.mkdirSync(out, { recursive: true })
for (const lang of ['en', 'zh']) {
  const t = TEXT[lang], o = await start({ lang, port: 9560 }), { ev } = o, notes = `${o.root}/notes`, draw = `${o.root}/draw`
  for (const d of [notes, draw]) fs.mkdirSync(d)
  try {
    fs.writeFileSync(`${draw}/shots.json`, JSON.stringify([{ name: 'box', kind: 'box', quote: t.one[0], comment: t.one[1] }, { name: 'one', kind: 'preview', quote: t.one[0], comment: t.one[1] }, { name: 'two', kind: 'preview', quote: t.two[0], comment: t.two[1] }]))
    execFileSync(`${buildHelper()}/Contents/MacOS/annotate`, ['--shot', draw, '-AppleLanguages', `(${lang === 'zh' ? 'zh-Hans' : 'en'})`])
    await ev(`window.resizeTo(${W}, ${H})`); await o.call('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 2, mobile: false }); await sleep(600)
    await o.click(`()=>[...document.querySelectorAll('button')].find(e=>/Toggle right sidebar|切换右侧边栏/.test(e.getAttribute('aria-label')||''))`); await sleep(600)
    const tag = async ([, , name]) => { // dropping a file does the same as pasting it
      fs.writeFileSync(`${notes}/${name}`, 'x'); const [x, y] = await ev(`const b=document.querySelector('[data-native-chat-prompt-editor]').getBoundingClientRect(); return [b.x+b.width/2,b.y+b.height/2]`)
      for (const type of ['dragEnter', 'dragOver', 'drop']) await o.call('Input.dispatchDragEvent', { type, x, y, data: { items: [], files: [`${notes}/${name}`], dragOperationsMask: 1 } })
      await o.until(`return [...document.querySelectorAll('[data-native-chat-file-reference]')].some(e=>e.title===${JSON.stringify(name)})`, 'the tag')
    }
    const page = async (name) => { await ev(`document.activeElement?.blur(); document.body.style.caretColor='transparent'`); await sleep(400); fs.writeFileSync(`${draw}/${name}.png`, Buffer.from((await o.call('Page.captureScreenshot', { format: 'png' })).data, 'base64')) }
    const rect = (find) => ev(`const e=(${find})(); const b=e.getBoundingClientRect(); return [b.x,b.y,b.width,b.height]`)
    const size = (name) => { const b = fs.readFileSync(`${draw}/${name}.png`); return [b.readUInt32BE(16) / 2, b.readUInt32BE(20) / 2] }
    const render = (name, html, w = W, h = H, scale = 2) => {
      fs.writeFileSync(`${draw}/${name}.html`, `<!doctype html><meta charset="utf-8">${html}`)
      execFileSync(CHROME, ['--headless=new', '--disable-gpu', '--hide-scrollbars', `--force-device-scale-factor=${scale}`, `--window-size=${w},${h}`, `--user-data-dir=${o.root}/chrome`, '--allow-file-access-from-files', `--screenshot=${out}/${name}.png`, `file://${draw}/${name}.html`], { stdio: 'ignore' })
      console.log(`${out}/${name}.png`)
    }
    const compose = (name, below, piece, over, pointer, height = H) => {
      const [w, h] = size(piece), x = Math.min(Math.max(over[0] + over[2] / 2 - w / 2, 8), W - w - 8), y = over[1] - 8 - h
      const arrow = pointer ? `<svg style="position:absolute;left:${over[0] + over[2] / 2}px;top:${over[1] + over[3] / 2 - 2}px" width="17" height="25" viewBox="0 0 17 25"><path d="M1 1v19l4.6-4.3 3 7 3.2-1.4-3-6.8H15z" fill="#000" stroke="#fff" stroke-width="1.4"/></svg>` : ''
      return `<div style="position:absolute;left:0;top:0;width:${W}px;height:${height}px;overflow:hidden"><style>html,body{margin:0}img{position:absolute}</style><img src="${below}.png" width="${W}" height="${height}" style="left:0;top:0"><img src="${piece}.png" width="${w}" height="${h}" style="left:${Math.round(x)}px;top:${Math.round(y)}px;border-radius:12px;box-shadow:0 0 0 .5px rgba(0,0,0,.22),0 10px 28px rgba(0,0,0,.2)">${arrow}</div>`
    }
    await tag(t.two)
    const line = `()=>{const e=[...document.querySelectorAll('p')].find(e=>/0\\.8/.test(e.textContent)).firstChild; const r=document.createRange(); r.selectNodeContents(e); return r}`
    const mark = () => ev(`const s=getSelection(); s.removeAllRanges(); s.addRange((${line})())`)
    await mark(); await page('write-page'); render(`${lang}-1`, compose('write', 'write-page', 'box', await rect(line)))
    if (lang === 'en') { // the cover: the same moment in a lower window, so that the note being written and the tag are close together
      const low = 560
      await o.call('Emulation.setDeviceMetricsOverride', { width: W, height: low, deviceScaleFactor: 2, mobile: false }); await sleep(700); await mark(); await page('cover-page')
      fs.copyFileSync(`${path.dirname(import.meta.dirname)}/assets/icon.png`, `${draw}/icon.png`)
      render('cover', `<body style="width:1600px;height:1000px;background:#f4f1ea;position:relative;overflow:hidden;font-family:-apple-system,'Helvetica Neue',sans-serif;color:#2b2a27">
        <img src="icon.png" style="left:96px;top:72px;width:104px;border-radius:24px;box-shadow:0 0 0 1px rgba(0,0,0,.08)">
        <div style="position:absolute;left:228px;top:72px;font:700 82px/104px -apple-system,'Helvetica Neue',sans-serif;letter-spacing:-2px">Annotate Replies</div>
        <div style="position:absolute;left:96px;top:204px;width:1420px;font-size:36px;line-height:50px;color:#6b665b">Select part of a reply in Orca, write a note next to it, and collect your notes as tags in the message box.</div>
        <div style="position:absolute;left:96px;top:344px;width:1408px;height:800px;overflow:hidden;border-radius:22px;background:#fff;box-shadow:0 0 0 1px rgba(0,0,0,.1),0 24px 70px rgba(60,50,20,.18)"><div style="position:absolute;left:0;top:0;transform-origin:0 0;transform:scale(1.6) translate(-330px,-100px)">${compose('cover', 'cover-page', 'box', await rect(line), false, low)}</div></div>`, 1600, 1000, 1)
      await o.call('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 2, mobile: false }); await sleep(700)
    }
    await ev('getSelection().removeAllRanges()'); await tag(t.one); await page('tags-page'); render(`${lang}-2`, compose('tags', 'tags-page', 'two', await rect(`()=>[...document.querySelectorAll('[data-native-chat-file-reference]')][0]`), true))
    await o.send(t.more); for (let i = 0; i < 200 && o.sent().length < 2; i++) await sleep(200)
    await sleep(2500); await page('sent-page'); render(`${lang}-3`, compose('sent', 'sent-page', 'one', await rect(`()=>document.querySelector('button[title*=${JSON.stringify(t.one[2].slice(0, 8))}]')`), true))
  } finally { await o.stop() }
}
clearTrial()
