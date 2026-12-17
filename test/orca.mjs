// A second, separate Orca for the trials: its own profile and home, a stand-in Claude, no network. The Orca you are using is not
// touched. It relies on the switches Orca keeps for its own end-to-end tests (ORCA_E2E_*).
import { execFileSync, spawn } from 'node:child_process'
import fs from 'node:fs'
import { homedir } from 'node:os'
import path from 'node:path'

const ORCA = '/Applications/Orca.app/Contents'
const LSREGISTER = '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'
/** Trials build the helper here, under a name of its own, so the permission of the one you installed stays as it is. Not in
 *  /private/tmp: macOS does not keep track of programs there, and their entry in the accessibility list could not be removed. */
export const DEN = `${homedir()}/Library/Caches/annotate-trial`, TRIAL = 'io.github.elio2000.orca-annotate.trial'

/** Removes what trials built, and their entry in the accessibility list. */
export function clearTrial() {
  for (const a of fs.globSync(`${DEN}/**/Annotate Replies.app`)) {
    try { execFileSync(LSREGISTER, ['-f', a]); execFileSync('/usr/bin/tccutil', ['reset', 'Accessibility', TRIAL], { stdio: 'ignore' }); execFileSync(LSREGISTER, ['-u', a]) } catch {}
  }
  fs.rmSync(DEN, { recursive: true, force: true })
}

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

/** lang: 'en' or 'zh'. window: show it (it then covers the screen) or keep it hidden. */
export async function start({ lang = 'en', window = false, port = 9555 } = {}) {
  const root = fs.realpathSync(fs.mkdtempSync('/private/tmp/annotate-')), profile = `${root}/profile`, home = `${profile}/home`, inputs = `${root}/inputs.jsonl`
  for (const d of [home, `${root}/bin`, `${root}/tmp`, `${root}/shop`]) fs.mkdirSync(d, { recursive: true })
  fs.writeFileSync(inputs, '')
  fs.writeFileSync(`${root}/bin/claude`, `#!/bin/sh\nexec '${process.execPath}' '${import.meta.dirname}/claude-stub.cjs' '${inputs}' ${lang} "$@"\n`, { mode: 0o755 })
  fs.writeFileSync(`${profile}/orca-data.json`, JSON.stringify({
    settings: { uiLanguage: lang, telemetry: { optedIn: false, installId: '00000000-0000-4000-8000-000000000000', existedBeforeTelemetryRelease: false } },
    onboarding: { flowVersion: 4, closedAt: 1, outcome: 'completed', lastCompletedStep: 5 },
    ui: {
      featureTipsSeenIds: ['chat-ui-here', 'bots-teammate', 'voice-dictation', 'orca-cli', 'cmd-j-palette', 'agent-session-search'], contextualToursAutoEligible: false,
      contextualToursSeenIds: ['workspace-board', 'browser', 'browser-extensions', 'tasks', 'automations', 'workspace-creation'], browserImportHintHidden: true,
      projectOrderManualDefaultNoticeDismissed: true, worktreeCardsIntroNoticeSeen: true, usagePercentageDisplayChangeNoticeDismissed: true, statusBarCompactChangeNoticeDismissed: true
    }
  }))
  const git = (...a) => execFileSync('/usr/bin/git', ['-C', `${root}/shop`, '-c', 'user.name=t', '-c', 'user.email=t@example.com', ...a])
  git('init', '-q', '-b', 'main'); fs.writeFileSync(`${root}/shop/README.md`, 'hi\n'); git('add', '.'); git('commit', '-qm', 'init')
  const base = { PATH: `${root}/bin:/usr/bin:/bin:/usr/sbin:/sbin`, HOME: home, USER: process.env.USER, LOGNAME: process.env.USER, SHELL: '/bin/zsh', TMPDIR: `${root}/tmp/`, LANG: 'en_US.UTF-8' }
  const log = fs.openSync(`${root}/orca.log`, 'w')
  const app = spawn(`${ORCA}/MacOS/Orca`, ['--password-store=basic', '--use-mock-keychain', `--remote-debugging-port=${port}`,
    '--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1 , EXCLUDE localhost', '-ApplePersistenceIgnoreState', 'YES'], {
    env: { ...base, ORCA_E2E_USER_DATA_DIR: profile, ORCA_E2E_HOME_DIR: home, ORCA_DISABLE_MACOS_LOGIN_SHELL: '1', [window ? 'ORCA_E2E_HEADFUL' : 'ORCA_E2E_HEADLESS']: '1' },
    stdio: ['ignore', log, log], detached: true
  })
  let target
  for (let i = 0; i < 80 && !target; i++) {
    await sleep(250)
    try { target = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find((t) => t.type === 'page' && t.url.includes('index.html')) } catch {}
  }
  if (!target) throw Error(`Orca did not start, see ${root}/orca.log`)
  const ws = new WebSocket(target.webSocketDebuggerUrl); await new Promise((r) => (ws.onopen = r))
  let id = 0; const waiting = new Map()
  ws.onmessage = (e) => { const m = JSON.parse(e.data); waiting.get(m.id)?.(m); waiting.delete(m.id) }
  const call = (method, params = {}) => new Promise((ok, no) => { waiting.set(++id, (m) => (m.error ? no(Error(m.error.message)) : ok(m.result))); ws.send(JSON.stringify({ id, method, params })) })
  /** Runs code in Orca's page. */
  const ev = async (body) => {
    const r = await call('Runtime.evaluate', { expression: `(async()=>{${body}})()`, awaitPromise: true, returnByValue: true, userGesture: true })
    if (r.exceptionDetails) throw Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text)
    return r.result.value
  }
  /** Waits for something on the page and clicks it with the page's own mouse, not yours. */
  const click = async (find, side = 0.5) => {
    let b
    for (let i = 0; i < 60 && !b; i++) { b = await ev(`const e=(${find})(); if(!e) return null; const r=e.getBoundingClientRect(); return r.width?[r.x+r.width*${side},r.y+r.height/2]:null`); if (!b) await sleep(150) }
    if (!b) throw Error(`not found: ${find}`)
    for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) await call('Input.dispatchMouseEvent', { type, x: b[0], y: b[1], button: type === 'mouseMoved' ? 'none' : 'left', clickCount: type === 'mouseMoved' ? 0 : 1 })
  }
  const until = async (body, what, most = 30000) => { for (let t = 0; t < most; t += 150) { if (await ev(body)) return; await sleep(150) } throw Error(`never came: ${what}`) }
  /** Types into the message box and sends it. */
  const send = async (text) => {
    await ev(`const e=document.querySelector('[data-native-chat-prompt-editor]'); e.focus(); const s=getSelection(); s.selectAllChildren(e); s.collapseToEnd()`); await call('Input.insertText', { text }); await sleep(300)
    for (const type of ['rawKeyDown', 'keyUp']) await call('Input.dispatchKeyEvent', { type, key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13, nativeVirtualKeyCode: 13 })
  }
  /** The orca command, talking to this Orca only. */
  const cli = (...a) => execFileSync(`${ORCA}/Resources/bin/orca`, a, { env: { ...base, ORCA_USER_DATA_PATH: profile }, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] })
  const sent = () => fs.readFileSync(inputs, 'utf8').trim().split('\n').filter(Boolean).map((l) => JSON.parse(l).content.map((c) => c.text).join(''))
  const stop = async () => {
    ws.close(); try { process.kill(app.pid) } catch {}
    await sleep(1500)
    for (const l of execFileSync('/bin/ps', ['-axEo', 'pid=,command='], { encoding: 'utf8', maxBuffer: 1 << 28 }).split('\n')) {
      const p = Number(l.trim().split(' ')[0])
      if (l.includes(root) && p !== process.pid) try { process.kill(p, 'SIGKILL') } catch {}
    }
    await sleep(300); fs.rmSync(root, { recursive: true, force: true })
  }
  const o = { root, profile, pid: app.pid, call, ev, click, until, send, cli, sent, stop }
  try { await chat(o, lang) } catch (e) { await stop(); throw e }
  return o
}

/** Adds an empty repository, opens a Claude chat and has it answer once. */
async function chat({ root, ev, click, until, send }, lang) {
  await until(`return !!window.api?.repos && /添加项目|Add (a )?project/i.test(document.body?.innerText ?? '')`, 'the main window')
  await ev(`const r=await window.api.repos.add({path:${JSON.stringify(`${root}/shop`)}}); if(r.error) throw Error(r.error)`)
  await click(`()=>[...document.querySelectorAll('[role=option]')].find(e=>/main/.test(e.innerText))`)
  await click(`()=>document.querySelector('button[aria-label="新标签页"],button[aria-label="New tab"]')`)
  await click(`()=>[...document.querySelectorAll('[role=menuitem]')].find(e=>/^Claude/.test(e.innerText))`, 0.95)
  await click(`()=>[...document.querySelectorAll('button')].find(e=>/启动聊天|Launch chat/.test(e.innerText))`)
  await until(`return !!document.querySelector('[data-native-chat-prompt-editor]')`, 'the message box')
  await sleep(800)
  await send(lang === 'zh' ? '改了哪些地方？' : 'What did you change?')
  await until(`return [...document.querySelectorAll('p')].some(e=>/0\\.8/.test(e.textContent))`, 'the first answer')
  await sleep(500)
}

/** Builds the helper with the parts that drive the mouse (Drive.swift) and draw it to files (Shots.swift). Every build is a new
 *  program to macOS, which then asks for the permission again; with a certificate of your own it asks once (ANNOTATE_SIGN,
 *  ANNOTATE_KEYCHAIN, and ANNOTATE_BUNDLE for a name that already has it). `keep` uses the last build if it is still there. */
export function buildHelper({ keep = false } = {}) {
  const root = path.dirname(import.meta.dirname), app = `${DEN}/build/Annotate Replies.app`; if (keep && fs.existsSync(app)) return app
  clearTrial(); const files = fs.readdirSync(`${root}/helper`).filter((f) => f.endsWith('.swift')).map((f) => `${root}/helper/${f}`)
  fs.mkdirSync(`${app}/Contents/MacOS`, { recursive: true })
  const { ANNOTATE_SIGN: who = '-', ANNOTATE_KEYCHAIN: chain, ANNOTATE_BUNDLE: bundle = TRIAL } = process.env
  fs.writeFileSync(`${app}/Contents/Info.plist`, fs.readFileSync(`${root}/helper/Info.plist`, 'utf8').replace(/io\.github\.elio2000\.orca-annotate/, bundle))
  execFileSync('/usr/bin/xcrun', ['swiftc', '-O', '-swift-version', '5', '-o', `${app}/Contents/MacOS/annotate`, ...files, '-D', 'TESTING', `${import.meta.dirname}/Drive.swift`, `${import.meta.dirname}/Shots.swift`])
  execFileSync('/usr/bin/codesign', ['--force', '--sign', who, ...(chain ? ['--keychain', chain] : []), app], { stdio: 'ignore' })
  return app
}
