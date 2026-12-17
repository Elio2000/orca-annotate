// The whole way with a real mouse and keyboard in a real Orca: node test/try.mjs [en|zh] [folder for screenshots]
// Opens a separate Orca (orca.mjs) over your screen for about a minute and a half; move the mouse and it stops. The first time
// macOS asks for the accessibility permission for the trial build and this stops. Give it, then start this again with --keep.
import { execFileSync, spawn } from 'node:child_process'
import fs from 'node:fs'
import { buildHelper, sleep, start } from './orca.mjs'

const keep = process.argv.includes('--keep'), [lang = 'en', shots] = process.argv.slice(2).filter((a) => a !== '--keep'), zh = lang === 'zh'
const T = zh
  ? { one: /降到 0\.8/, item: /请求失败/, other: /没有结果/, last: /接下来/, a: '是哪台机器上量的？', b: '试几次？\n写清楚/别含糊', tagA: '批注 是哪台机器上量的？.md', tagB: '批注 试几次？ 写清楚／别含糊.md', quit: '算了', lost: '没地方放', send: '另外把最后一段写短一点', head: '我在对话里选中了这一段：', mid: '我的批注：' }
  : { one: /now loads in 0\.8/, item: /failed request/, other: /Empty results/, last: /Next I will/, a: 'Isn\'t that the dev machine?', b: 'How often?\nSay it here/there', tagA: 'Note - Isn\'t that the dev machine?.md', tagB: 'Note - How often? Say it here／there.md', quit: 'never mind', lost: 'nowhere to go', send: 'And make the last part shorter', head: 'I selected this passage in our chat:', mid: 'My note:' }
const clip = () => execFileSync('/usr/bin/pbpaste', { env: { LC_ALL: 'en_US.UTF-8' } }).toString()
const o = await start({ lang, window: true }), { ev } = o, mine = `${o.root}/mine`; fs.mkdirSync(mine)
const app = buildHelper({ keep })
let k = 0, bad = 0
const same = (what, got, want) => { const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) bad++; console.log(ok ? 'ok  ' : 'BAD ', what, ok ? '' : `\n     got  ${JSON.stringify(got)}\n     want ${JSON.stringify(want)}`) }
const yes = (what, ok, more = '') => { if (!ok) bad++; console.log(ok ? 'ok  ' : 'BAD ', what, more) }
const snap = (name, box) => shots && execFileSync('/usr/sbin/screencapture', ['-x', '-R', box.map(Math.round).join(), `${shots}/${name}-${lang}.png`])

async function drive(steps, during) {
  await ev('getSelection().removeAllRanges(); window.__pop=[]') // dragging on selected text would drag the text away
  const plan = `${o.root}/plan${++k}.json`, out = `${o.root}/out${k}.json`
  fs.writeFileSync(plan, JSON.stringify({ out, steps: [{ do: 'wait', s: 2.4 }, ...steps] })) // Orca's page takes about 2 s to become readable
  const p = spawn('/usr/bin/open', ['-n', '-g', '-W', '--env', `ORCA_ANNOTATE_PID=${o.pid}`, '--env', `ORCA_ANNOTATE_HOME=${mine}`, '-a', app, '--args', '--drive', plan, '-AppleLanguages', `(${zh ? 'zh-Hans' : 'en'})`], { stdio: 'ignore' })
  const done = new Promise((r) => p.on('exit', r)); await during?.()
  await Promise.race([done, sleep(25000)])
  const waits = fs.existsSync(`${mine}/state`) && /permission/.test(fs.readFileSync(`${mine}/state`, 'utf8'))
  const n = fs.existsSync(out) ? JSON.parse(fs.readFileSync(out)) : [{ stopped: waits ? 'macOS wants your permission first, then --keep' : 'no result' }], s = n.find((x) => x.stopped)
  if (s) throw Error(`stopped: ${JSON.stringify(s)}`)
  return Object.assign({}, ...n)
}
// Every frame in which Orca's own "Add to chat" can be seen, to compare with the moment our button covers it.
await ev(`window.__pop=[]; const f=()=>{const e=[...document.querySelectorAll('[data-slot=popover-content]')].find(e=>/添加到聊天|Add to chat/.test(e.innerText)); if(e){const b=e.getBoundingClientRect(); window.__pop.push([Date.now(),Number(getComputedStyle(e).opacity),screenX+b.x,screenY+b.y,b.width,b.height])} requestAnimationFrame(f)}; requestAnimationFrame(f)`)
const pop = () => ev(`return window.__pop`), framesAfter = async (t) => (await pop()).filter((f) => f[0] > t).length
const tags = () => ev(`return [...document.querySelectorAll('[data-native-chat-prompt-editor] [data-native-chat-file-reference]')].map(e=>e.title)`)
const spot = (re) => ev(`const e=[...document.querySelectorAll('p,li')].filter(e=>${re}.test(e.textContent)&&!e.closest('[data-native-chat-prompt-editor]')).at(-1); e.scrollIntoView({block:'center'}); await new Promise(r=>setTimeout(r,300)); const r=document.createRange(); r.selectNodeContents(e); const b=r.getClientRects()[0]; return {at:[screenX+b.left+1,screenY+b.top+b.height/2,screenX+b.right+2,screenY+b.top+b.height/2], text:e.textContent.split('\\n')[0]}`)
const middle = (css, i = 0) => ev(`const b=[...document.querySelectorAll(${JSON.stringify(css)})].at(${i}).getBoundingClientRect(); return [screenX+b.x+b.width/2,screenY+b.y+b.height/2]`)
const win = await ev('return [screenX,screenY,innerWidth,innerHeight]'), view = [win[0] + 281, win[1] + 37, 1104, 690]
const covered = (what, n, frames) => {
  const r = n.button_settled, f = frames.reduce((x, y) => (y[4] > (x?.[4] ?? 0) ? y : x), null), seen = frames.find((x) => x[1] > 0.05)
  yes(what, f && r[0] <= f[2] && r[1] <= f[3] && r[0] + r[2] >= f[2] + f[4] && r[1] + r[3] >= f[3] + f[5], `ours ${seen ? Math.round(seen[0] - n.button_at) : '?'} ms ahead; ours ${r?.map((v) => v.toFixed(1))}, theirs ${f?.slice(2).map((v) => v.toFixed(1))}`)
}
try {
  const a = await spot(T.one), b = await spot(T.item), was = clip()
  let n = await drive([{ do: 'drag', at: a.at }, { do: 'button' }, { do: 'write', text: T.a }, { do: 'wait', s: 1.4 }, { do: 'key', name: 'return' }], async () => { await sleep(4000); snap('button', view); await sleep(1500); snap('box', view) })
  covered('our button covers Orca’s own', n, await pop()); same('the selected text', n.text, a.text); yes('the box is open and has the keyboard', n.box_open && n.box_has_keyboard)
  same('Orca’s own button is gone by then', await framesAfter(n.box_at), 0); same('the note is a tag in the message box', await tags(), [T.tagA])
  same('what the tag holds', fs.readFileSync(`${mine}/notes/${T.tagA}`, 'utf8'), `${T.head}\n\n> ${a.text}\n\n${T.mid}\n\n${T.a}\n`); same('the clipboard is as it was', clip(), was)

  await drive([{ do: 'drag', at: b.at }, { do: 'button' }, { do: 'write', text: T.b }, { do: 'key', name: 'return' }]); same('a second note goes after it', await tags(), [T.tagA, T.tagB])
  n = await drive([{ do: 'hover', at: await middle('[data-native-chat-prompt-editor] [data-native-chat-file-reference]', 1), wait: 1.2 }, { do: 'hover', at: [win[0] + 700, win[1] + 300], shown: false }], async () => { await sleep(4600); snap('tags', view) })
  yes('resting on a tag shows the note, leaving hides it', Array.isArray(n.preview)); same('the tags are untouched', (await tags()).length, 2)

  const c = await spot(T.last); n = await drive([{ do: 'drag', at: c.at }, { do: 'button', press: false }, { do: 'scroll' }, { do: 'wait', s: 0.6 }])
  yes('scrolling hides the button', Array.isArray(n.button_gone)); same('Orca closed its own within 0.6 s', await framesAfter(n.button_at + 600), 0)
  same('selection and focus are where they were', await ev(`return [String(getSelection()), document.activeElement.getAttribute('role'), document.querySelectorAll('[data-slot=tooltip-content]').length]`), [c.text, 'region', 0])
  await drive([{ do: 'drag', at: (await spot(T.last)).at }, { do: 'button' }, { do: 'write', text: T.quit }, { do: 'key', name: 'escape', wait: 0.6 }]); same('Esc adds nothing', (await tags()).length, 2)
  const w = await spot(T.last); n = await drive([{ do: 'double', at: [w.at[0] + 40, w.at[1]] }, { do: 'button', press: false }, { do: 'wait', s: 0.4 }]); covered('a double click too', n, await pop())
  if (zh) { // n i h a o; Return puts the letters in and must not save; Return again saves
    n = await drive([{ do: 'drag', at: (await spot(T.other)).at }, { do: 'button' }, { do: 'input', id: 'com.apple.inputmethod.SCIM.ITABC' }, { do: 'keys', codes: [45, 34, 4, 0, 31, 36] }, { do: 'key', name: 'return' }, { do: 'input' }])
    yes('Return while choosing a word does not save', n.box_open && !n.choosing && n.field === 'nihao', n.field); same('Return after that does', (await tags()).length, 3)
  }
  await o.send(T.send); for (let i = 0; i < 200 && o.sent().length < 2; i++) await sleep(200)
  const got = o.sent()[1] ?? ''; yes('the agent gets the files and the sentence', got.startsWith(`@"${mine}/notes/${T.tagA}" @"`) && got.endsWith(T.send), got)
  await sleep(3000); n = await drive([{ do: 'hover', at: await middle('button[title*="Note - "],button[title*="批注 "]', 0), wait: 1.2 }], async () => { await sleep(4600); snap('sent', view) }); yes('the card in the sent message shows the note as well', Array.isArray(n.preview))

  const box = (how) => ev(`document.querySelector('[data-native-chat-prompt-editor]').style.display='${how}'`)
  n = await drive([{ do: 'drag', at: (await spot(T.one)).at }, { do: 'button' }, { do: 'write', text: T.lost }, { do: 'wait', s: 2 }, { do: 'key', name: 'return', wait: 1.5 }, { do: 'clipboard' }], async () => { await sleep(5500); await box('none') }); same('no message box any more: the note is on the clipboard', n.clipboard, `> ${a.text}\n\n${T.lost}\n\n`)
  n = await drive([{ do: 'drag', at: (await spot(T.one)).at }, { do: 'button', press: false }]); const left = await pop(); same('no button where there is no message box', n.button, 'never'); yes('and Orca’s own stays there', left.length && left.at(-1)[0] - left[0][0] > 1500)
} catch (e) { bad++; console.log('BAD ', e.message) } finally { console.log(fs.existsSync(`${mine}/log.txt`) ? fs.readFileSync(`${mine}/log.txt`, 'utf8') : 'no log'); await o.stop() }
console.log(bad ? `${bad} wrong` : 'all right'); process.exit(bad ? 1 : 0)
