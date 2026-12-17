// The plugin's life: node test/plugin.mjs [en|zh]. Installs this folder into a separate, hidden Orca, on a Mac that at first seems to
// have no Command Line Tools and then a broken source file; after that the worker builds the helper, and it has to start, stop and
// come back with the plugin. Your screen and your Orca are left alone.
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { DEN, TRIAL, clearTrial, sleep, start } from './orca.mjs'

const BUNDLE = 'io.github.elio2000.orca-annotate'; clearTrial()
const lang = process.argv[2] ?? 'en', here = path.dirname(import.meta.dirname), o = await start({ lang, port: 9559 }), dir = `${o.root}/plugin`, mine = DEN
let bad = 0
const yes = (what, ok, more = '') => { if (!ok) bad++; console.log(ok ? 'ok  ' : 'BAD ', what, more) }
const until = async (what, f, most = 8000) => { for (let t = 0; t < most; t += 200) { if (await f()) return yes(what, true, `(${t} ms)`); await sleep(200) } yes(what, false) }
const approve = (...a) => { // asks without approval first, to get the fingerprint; only ever for this throwaway Orca
  try { o.cli(...a, '--json') } catch (e) { const d = JSON.parse(e.stdout).error; if (d.code !== 'approval_required') throw Error(d.message); o.cli(...a, '--approve', d.data.approvalFingerprint) }
}
const helpers = () => execFileSync('/bin/ps', ['-axo', 'pid=,command='], { encoding: 'utf8' }).split('\n').filter((l) => l.includes('MacOS/annotate --owner') && l.includes(DEN)).map((l) => l.trim())
const bar = () => o.ev(`return [...document.querySelectorAll('button,[role=button]')].filter(e=>/^(Annotate|批注)/.test(e.innerText.trim())&&e.getBoundingClientRect().y>innerHeight-40).map(e=>e.innerText.trim())`)
const another = (old) => () => { const h = helpers(); return h.length === 1 && h[0] !== old } // asked once: it may end between two looks
const says = (re) => async () => re.test((await bar())[0] ?? '')
const state = (word) => (word ? fs.writeFileSync(`${mine}/state`, word) : fs.existsSync(`${mine}/state`) && fs.readFileSync(`${mine}/state`, 'utf8'))
try {
  fs.cpSync(here, dir, { recursive: true, filter: (f) => !f.includes('/.git') })
  // For the trial the helper watches this Orca only and keeps its things in the trial's folder. Nothing else differs.
  const w = fs.readFileSync(`${dir}/worker.mjs`, 'utf8').replace(`path.join(homedir(), '.orca-annotate')`, `'${mine}'`).replace(`'--args', '--owner'`, `'--env', 'ORCA_ANNOTATE_PID=${o.pid}', '--env', 'ORCA_ANNOTATE_HOME=${mine}', '--env', 'ORCA_ANNOTATE_QUIET=1', '--args', '--owner'`).replace(`const BUNDLE = '${BUNDLE}'`, `const BUNDLE = '${TRIAL}'`)
    .replace(`run('/usr/bin/xcode-select', ['-p'])`, `run('/bin/cat', ['${o.root}/tools'])`).replace('10_000', '1_000').replace(`path.join(import.meta.dirname, 'helper')`, `'${o.root}/source'`)
  for (const s of [`const HOME = '${mine}'`, 'ORCA_ANNOTATE_PID', `BUNDLE = '${TRIAL}'`, `${o.root}/tools`, '1_000)', `const SOURCES = '${o.root}/source'`]) if (!w.includes(s)) throw Error(`worker.mjs has changed: this replacement has to follow: ${s}`)
  fs.writeFileSync(`${dir}/worker.mjs`, w); fs.cpSync(`${dir}/helper`, `${o.root}/source`, { recursive: true }); const plist = `${o.root}/source/Info.plist`; fs.writeFileSync(plist, fs.readFileSync(plist, 'utf8').replace(BUNDLE, TRIAL)); fs.writeFileSync(`${o.root}/source/Broken.swift`, 'let x: Int = "no"')
  o.cli('plugin', 'system', 'on'); approve('plugin', 'install', dir)
  await until('no Command Line Tools: says so', says(/Command Line Tools|命令行工具/))
  fs.writeFileSync(`${o.root}/tools`, '/'); await until('they are there now: starts building by itself', says(/getting ready|准备/), 4000)
  await until('a source that does not build: says so', says(/could not be built|没编译成功/), 60000)
  const press = () => o.click(`()=>[...document.querySelectorAll('button,[role=button]')].find(e=>/^(Annotate|批注)/.test(e.innerText.trim())&&e.getBoundingClientRect().y>innerHeight-40)`)
  fs.rmSync(`${o.root}/source/Broken.swift`); await press()
  await until('a click tries again, and it is built and started', () => helpers().length === 1, 120000)
  await until('the helper reports its state', () => ['ready', 'permission'].includes(state()))
  if (state() === 'permission') {
    await until('asks for the permission', says(/permission|权限/)); const first = helpers()[0]; fs.rmSync(`${mine}/state`); await press()
    await until('a click clears an old entry and asks again', () => another(first)() && state() === 'permission'); state('ready') // as if it had been given
  }
  await until('then leaves the status bar alone', async () => (await bar()).length === 0)
  const running = helpers()[0], pid = Number(running.split(' ')[0]), built = fs.readdirSync(`${mine}/app`); process.kill(pid, 'SIGKILL')
  await until('comes back after a crash', another(running))
  o.cli('plugin', 'disable', 'local.annotate'); await until('goes with the plugin', () => helpers().length === 0)
  const t = Date.now(); approve('plugin', 'enable', 'local.annotate'); await until('comes back with it', () => helpers().length === 1)
  yes('without building again', Date.now() - t < 4000 && String(fs.readdirSync(`${mine}/app`)) === String(built))
  console.log(o.cli('plugin', 'logs', 'local.annotate').trim().split('\n').map((l) => l.slice(0, 220)).join('\n'))
} catch (e) { bad++; console.log('BAD ', e.stdout || e.message) } finally {
  process.kill(o.pid); await until('goes with Orca', () => helpers().length === 0, 12000)
  await o.stop(); clearTrial()
}
console.log(bad ? `${bad} wrong` : 'all right'); process.exit(bad ? 1 : 0)
