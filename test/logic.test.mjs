// The rules in helper/Logic.swift, checked without Orca: `orca plugin test .` or `node --test test/logic.test.mjs`. Needs a Mac.
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { after, before, test } from 'node:test'

const DRIVER = `
import CoreGraphics
import Foundation
func box(_ v: Any?) -> CGRect { let a = (v as! [NSNumber]).map { $0.doubleValue }; return CGRect(x: a[0], y: a[1], width: a[2], height: a[3]) }
func size(_ v: Any?) -> CGSize { let a = (v as! [NSNumber]).map { $0.doubleValue }; return CGSize(width: a[0], height: a[1]) }
func flat(_ r: CGRect) -> [CGFloat] { [r.minX, r.minY, r.width, r.height] }
let q = try! JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as! [String: Any]
func s(_ k: String) -> String { q[k] as! String }
let zh = q["zh"] as? Bool ?? false
var out: Any = NSNull()
switch s("f") {
case "plain": out = Logic.plain(quote: s("quote"), comment: s("comment"))
case "note": out = Logic.note(quote: s("quote"), comment: s("comment"), zh: zh)
case "parse": if let p = Logic.parse(s("text")) { out = [p.quote, p.comment] }
case "title": out = Logic.title(s("comment"), zh: zh)
case "unique": let t = q["taken"] as! [String]; out = Logic.unique(s("title")) { t.contains($0) }
case "noteName": out = Logic.noteName(s("label")) ?? NSNull() as Any
case "card": let r = Logic.card(selection: box(q["sel"]), size: size(q["size"]), window: box(q["win"]), side: q["side"] as? Bool); out = [r.origin.x, r.origin.y, r.above]
case "native": let m = box(q["mouse"]); out = flat(Logic.native(mouse: m.origin, window: box(q["win"])))
case "pill": out = flat(Logic.pill(over: box(q["over"]), size: size(q["size"])))
case "composer": out = Logic.composer((q["boxes"] as! [Any]).map { box($0) }, selection: box(q["sel"])) ?? -1
default: out = Logic.typed(s("value"), hints: q["hints"] as! [String])
}
print(String(data: try! JSONSerialization.data(withJSONObject: [out]), encoding: .utf8)!)
`
const root = path.dirname(import.meta.dirname), dir = fs.mkdtempSync(path.join(tmpdir(), 'annotate-')), WIN = [0, 0, 1000, 800]
before(() => {
  fs.writeFileSync(path.join(dir, 'main.swift'), DRIVER)
  execFileSync('/usr/bin/xcrun', ['swiftc', '-swift-version', '5', '-o', path.join(dir, 'run'), path.join(root, 'helper/Logic.swift'), path.join(dir, 'main.swift')])
})
after(() => fs.rmSync(dir, { recursive: true, force: true }))
const ask = (f, args) => JSON.parse(execFileSync(path.join(dir, 'run'), { input: JSON.stringify({ f, ...args }), encoding: 'utf8' }))[0]

test('on the clipboard a note is the quote, then the comment', () => {
  assert.equal(ask('plain', { quote: '  first\n\nsecond line\r\nthird ', comment: 'ok' }), '> first\n>\n> second line\n> third\n\nok\n\n')
})
test('long quotes are cut, empty lines in the comment collapse', () => {
  const [quote, ...said] = ask('plain', { quote: 'x'.repeat(2000), comment: 'a\n\n\n\nb\nc\n' }).split('\n\n')
  assert.equal(quote, `> ${'x'.repeat(1499)}…`)
  assert.deepEqual(said, ['a', 'b\nc', ''])
})
test('a note says who is speaking and reads back, in both languages', () => {
  const text = ask('note', { quote: 'one\n\ntwo', comment: 'shorter\n\nand in English' })
  assert.equal(text, 'I selected this passage in our chat:\n\n> one\n>\n> two\n\nMy note:\n\nshorter\n\nand in English\n')
  for (const zh of [true, false]) assert.deepEqual(ask('parse', { text: ask('note', { quote: 'My note:\n\n我的批注：', comment: 'c', zh }) }), ['My note:\n\n我的批注：', 'c'])
  assert.equal(ask('parse', { text: 'someone else’s file' }), null)
})
test('the tag shows the start of the comment and is a safe file name', () => {
  assert.equal(ask('title', { comment: 'this number is wrong' }), 'Note - this number is wrong')
  assert.equal(ask('title', { comment: 'a'.repeat(33) }), `Note - ${'a'.repeat(32)}…`)
  assert.equal(ask('title', { comment: '一二三四五六七八九十一二三四五六七', zh: true }), '批注 一二三四五六七八九十一二三四五六…')
  assert.equal(ask('title', { comment: 'a/b:c\n"d" @e #3? don\'t' }), 'Note - a／b：c ＂d＂ ＠e ＃3? don\'t')
})
test('the same words again get a number', () => {
  assert.equal(ask('unique', { title: 'Note - ok', taken: [] }), 'Note - ok.md')
  assert.equal(ask('unique', { title: 'Note - ok', taken: ['Note - ok.md', 'Note - ok 2.md'] }), 'Note - ok 3.md')
})
test('a tag is told from everything else under the pointer', () => {
  const cases = { 'File: Note - ok.md': 'Note - ok.md', 'Open file: Note - ok.md MD': 'Note - ok.md', '文件：批注 好.md': '批注 好.md', 'Datei: Note - ok.md': 'Note - ok.md',
    'File: readme.md': null, 'Message 2 of 2: @"/Users/x/notes/Note - ok.md" and': null, 'File: Note - a.md\nNote - a.md\n and': null }
  for (const [label, name] of Object.entries(cases)) assert.equal(ask('noteName', { label }), name, label)
})
test('the box stays by the selection and inside the window', () => {
  const at = (sel, side) => ask('card', { sel, size: [320, 90], win: WIN, ...(side === undefined ? {} : { side }) })
  assert.deepEqual(at([400, 300, 200, 40]), [340, 202, true]) // room above: 500-160, 300-8-90
  assert.deepEqual(at([400, 40, 200, 40]), [340, 88, false]) // none above: 40+40+8
  assert.deepEqual(at([900, 300, 80, 40]), [672, 202, true]) // 1000-320-8
  assert.deepEqual(at([0, 0, 1000, 800]), [340, 8, true]) // everything selected
  assert.deepEqual(at([400, 40, 200, 40], true), [340, 8, true]) // stays on the side it opened on
})
test('the button covers Orca’s own', () => {
  assert.deepEqual(ask('native', { mouse: [500, 400, 0, 0], win: WIN }), [500, 363, 104, 31]) // 400-6-31
  assert.deepEqual(ask('native', { mouse: [980, 400, 0, 0], win: WIN }), [888, 363, 104, 31]) // 1000-8-104
  assert.deepEqual(ask('native', { mouse: [500, 40, 0, 0], win: WIN }), [500, 46, 104, 31]) // no room above
  assert.deepEqual(ask('pill', { over: [650, 121.5, 94.8, 30.5], size: [73.2, 30] }), [649, 120, 97, 33]) // as measured in Orca 1.4.312
  assert.equal(ask('pill', { over: [650, 121.5, 94.8, 30.5], size: [140, 30] })[2], 140)
})
test('the message box is the lowest wide one in the same column', () => {
  const sel = [100, 200, 300, 40], right = [520, 720, 400, 60]
  assert.equal(ask('composer', { boxes: [[20, 30, 400, 24], [60, 400, 400, 60], [60, 700, 400, 60], right], sel }), 2)
  assert.equal(ask('composer', { boxes: [[100, 700, 80, 24], right], sel }), -1)
})
test('an empty message box that reports its hint counts as empty', () => {
  const hint = 'Ask anything, @ to mention files'
  assert.equal(ask('typed', { value: `${hint}\n`, hints: [hint] }), '')
  assert.equal(ask('typed', { value: `${hint}\nhello`, hints: ['', hint] }), `${hint}\nhello`)
})
