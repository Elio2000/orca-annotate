// Orca's plugin API cannot read the selection in a chat, draw next to it, or write into the message box, so a small Mac helper
// does that. This worker builds it from helper/*.swift on this Mac (nothing is downloaded), starts it, and starts it again if it
// crashes. The helper watches this process and ends with it: it runs only while Orca is open and the plugin is on.
import { execFile, spawn } from 'node:child_process'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import { homedir, release } from 'node:os'
import path from 'node:path'
import { promisify } from 'node:util'

const run = promisify(execFile)
const HOME = path.join(homedir(), '.orca-annotate') // notes, log, the built helper
const SOURCES = path.join(import.meta.dirname, 'helper')
const APP = 'Annotate Replies.app'
const BUNDLE = 'io.github.elio2000.orca-annotate'
const LSREGISTER = '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'

const WORDS = {
  en: {
    tools: ['Annotate: needs Command Line Tools', 'Annotate Replies is built on your Mac and needs Apple’s Command Line Tools. Click to install them.'],
    building: ['Annotate: getting ready…', 'Building the helper, this takes a few seconds.'],
    failed: ['Annotate: could not be built', 'Click to try again. The reason is in: orca plugin logs elio2000.annotate'],
    permission: ['Annotate: needs permission', 'Turn on “Annotate Replies” in System Settings → Privacy & Security → Accessibility. Already on? Click to be asked again.'],
    ready: 'Annotate Replies is on. Select part of a reply and press “Annotate”.',
    mac: 'Annotate Replies works on macOS 14 or later only.'
  },
  zh: {
    tools: ['批注：缺命令行工具', '批注的小程序要在你的电脑上现编译，需要苹果的命令行工具。点一下安装。'],
    building: ['批注：准备中…', '正在编译小程序，要几秒。'],
    failed: ['批注：没编译成功', '点一下重试。原因看：orca plugin logs elio2000.annotate'],
    permission: ['批注：缺权限', '在「系统设置 → 隐私与安全性 → 辅助功能」里打开「Annotate Replies」。已经开了还这样，就点一下，让系统重新问。'],
    ready: '批注在用：选中回复里的一段，点旁边的「批注」。',
    mac: '批注只能在 macOS 14 及以上用。'
  }
}

export default async function activate(orca) {
  const zh = await run('/usr/bin/defaults', ['read', '-g', 'AppleLanguages']).then((r) => /^\W*zh/.test(r.stdout), () => false)
  const words = zh ? WORDS.zh : WORDS.en
  let state = 'building', askAgain = () => {}

  /** The status bar item shows only while something is missing. */
  const show = (next) => {
    state = next
    const [text, tooltip] = words[next] instanceof Array ? words[next] : []
    const tone = next === 'building' ? 'neutral' : 'warning'
    orca.host.call('statusBar.update', { id: 'annotate', visible: Boolean(text), ...(text ? { text, tooltip, tone } : {}) }).catch((e) => orca.log(`status bar: ${e.message}`))
  }

  orca.commands.register('annotate.check', () => {
    if (state === 'tools') spawn('/usr/bin/xcode-select', ['--install'], { stdio: 'ignore' })
    if (state === 'permission') void askAgain()
    if (state === 'failed') void start()
    return typeof words[state] === 'string' ? words[state] : words[state][1]
  })

  async function start() {
    show('building')
    try {
      while (!(await toolsInstalled())) {
        show('tools')
        await new Promise((r) => setTimeout(r, 10_000))
      }
      if (state !== 'building') show('building')
      const app = await build(orca.log), restart = keepRunning(app, orca.log)
      askAgain = async () => {
        await forgetPermission(app, orca.log)
        await restart()
      }
      const file = path.join(HOME, 'state') // the helper writes "permission" or "ready" here
      const read = () => show(fs.existsSync(file) && fs.readFileSync(file, 'utf8').trim() === 'permission' ? 'permission' : 'ready')
      fs.watchFile(file, { interval: 2000 }, read)
      setTimeout(read, 3000)
    } catch (e) {
      orca.log(`could not build the helper: ${e.stderr || e.message}`)
      show('failed')
    }
  }

  if (process.platform !== 'darwin' || Number(release().split('.')[0]) < 23) {
    state = 'mac'
    return orca.log(words.mac)
  }
  void start()
}

/** Asked in the way that never brings up Apple’s install window by itself. */
const toolsInstalled = () => run('/usr/bin/xcode-select', ['-p']).then((r) => fs.existsSync(r.stdout.trim()), () => false)

/** Builds the helper if these sources have not been built here yet, and returns where it is. */
async function build(log) {
  const files = fs.readdirSync(SOURCES).filter((f) => /\.(swift|plist)$/.test(f)).sort()
  const hash = createHash('sha256')
  for (const f of files) hash.update(`${f}\n`).update(fs.readFileSync(path.join(SOURCES, f)))
  const all = path.join(HOME, 'app'), name = hash.digest('hex').slice(0, 12), app = path.join(all, name, APP)
  if (fs.existsSync(app)) return app

  const began = Date.now(), fresh = path.join(all, `${name}.new`), inside = path.join(fresh, APP, 'Contents')
  fs.mkdirSync(HOME, { recursive: true, mode: 0o700 })
  fs.rmSync(fresh, { recursive: true, force: true })
  fs.mkdirSync(path.join(inside, 'MacOS'), { recursive: true })
  fs.copyFileSync(path.join(SOURCES, 'Info.plist'), path.join(inside, 'Info.plist'))
  const target = `${process.arch === 'x64' ? 'x86_64' : 'arm64'}-apple-macos14.0`
  const swift = files.filter((f) => f.endsWith('.swift')).map((f) => path.join(SOURCES, f))
  await run('/usr/bin/xcrun', ['swiftc', '-O', '-swift-version', '5', '-target', target, '-o', path.join(inside, 'MacOS', 'annotate'), ...swift], { timeout: 300_000 })
  await run('/usr/bin/codesign', ['--force', '--sign', '-', path.join(fresh, APP)])

  for (const d of fs.readdirSync(all)) if (d !== `${name}.new`) fs.rmSync(path.join(all, d), { recursive: true, force: true })
  fs.renameSync(fresh, path.join(all, name))
  log(`built the helper in ${Math.round((Date.now() - began) / 1000)} s`)
  await forgetPermission(app, log)
  return app
}

/** To macOS a new build is a new program. If an entry from an earlier one is still in the list, perhaps from before the plugin was
 *  removed and installed again, its switch looks on and does nothing. So the entry goes, and macOS asks afresh. */
async function forgetPermission(app, log) {
  await run(LSREGISTER, ['-f', app]).catch(() => {}) // tccutil only knows registered programs
  await run('/usr/bin/tccutil', ['reset', 'Accessibility', BUNDLE]).catch((e) => log(`tccutil: ${(e.stderr || e.message).trim()}`))
}

/** Starts the helper, and again if it ends while the plugin is on; gives up after five times in ten minutes. Returns a way to
 *  restart it. */
function keepRunning(app, log) {
  let tries = 0
  const launch = () => {
    const born = Date.now()
    spawn('/usr/bin/open', ['-W', '-n', '-g', '-a', app, '--args', '--owner', String(process.pid)], { stdio: 'ignore' })
      .on('error', (e) => log(`could not start the helper: ${e.message}`))
      .on('exit', () => {
        if (Date.now() - born > 600_000) tries = 0
        if (++tries > 5) return log('the helper keeps ending, not starting it again')
        setTimeout(launch, 1000)
      })
  }
  launch()
  return () => {
    tries = 0
    return run('/usr/bin/pkill', ['-f', `MacOS/annotate --owner ${process.pid}$`]).catch(() => {})
  }
}
