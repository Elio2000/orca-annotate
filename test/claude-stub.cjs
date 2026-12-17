// Stands in for Claude in the trials: speaks its stream-json format, answers every message with the same passage, needs no network
// and no account. Arguments: <file to record messages in> <language> and then whatever Orca passes.
const fs = require('node:fs')
const { randomUUID } = require('node:crypto')

const [log, lang, ...args] = process.argv.slice(2)
if (args.includes('--version') || args.includes('-v')) {
  console.log('2.1.346 (Claude Code)')
  process.exit(0)
}
const value = (name) => {
  const i = args.indexOf(name)
  return i < 0 ? args.find((a) => a.startsWith(`${name}=`))?.slice(name.length + 1) : args[i + 1]
}
const session_id = value('--session-id') ?? value('--resume') ?? randomUUID()
const out = (frame) => process.stdout.write(`${JSON.stringify({ session_id, uuid: randomUUID(), ...frame })}\n`)
const reply = {
  en: ['## What changed', '', 'The search page now loads in 0.8 s instead of 2.4 s.', 'Results no longer jump while you type.', '', '- Empty results show three suggestions.', '- A failed request is tried again.', '', 'Next I will move the filters to the new layout.'],
  zh: ['## 改了什么', '', '搜索页从 2.4 秒降到 0.8 秒。', '打字的时候结果不再跳动。', '', '- 没有结果时给三个建议。', '- 请求失败会再试。', '', '接下来把筛选移到新的布局里。']
}[lang].join('\n')

let buffer = '', started = false
process.stdin.setEncoding('utf8')
process.stdin.on('data', (chunk) => {
  buffer += chunk
  for (let i; (i = buffer.indexOf('\n')) !== -1; ) {
    const line = buffer.slice(0, i).trim()
    buffer = buffer.slice(i + 1)
    let frame
    try { frame = JSON.parse(line) } catch { continue }
    if (frame.type === 'user') {
      fs.appendFileSync(log, `${JSON.stringify(frame.message)}\n`)
      out({ ...frame, isReplay: true })
      setTimeout(() => {
        out({ type: 'assistant', parent_tool_use_id: null, message: { id: randomUUID(), role: 'assistant', model: 'claude-demo', content: [{ type: 'text', text: reply }] } })
        out({ type: 'result', subtype: 'success', is_error: false, terminal_reason: 'completed', result: reply })
      }, 300)
    } else if (frame.type === 'control_request') {
      const kind = frame.request?.subtype
      const answer = kind === 'initialize' ? { commands: [], models: [{ value: 'default', displayName: 'Default', description: '' }], account: {}, output_style: 'default', available_output_styles: ['default'] } : {}
      out({ type: 'control_response', response: { subtype: 'success', request_id: frame.request_id, response: answer } })
      if (kind === 'initialize' && !started) {
        started = true
        out({ type: 'system', subtype: 'init', model: 'claude-demo', cwd: process.cwd(), tools: [], mcp_servers: [], permissionMode: args.includes('--dangerously-skip-permissions') ? 'bypassPermissions' : 'default', slash_commands: [], apiKeySource: 'none', output_style: 'default' })
      }
    }
  }
})
process.stdin.on('end', () => process.exit(0))
