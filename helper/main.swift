// Annotate Replies, the helper. Select part of a reply in Orca, press the button that appears, write a comment, press Return:
// the note is now a tag in the message box. Rest the pointer on a tag to read it.
// It changes no file of Orca's, uses no network and does not listen to the keyboard. It looks at the mouse only while Orca is in
// front. The plugin's worker starts it and gives it its process number; when that process ends, so does this one.
import Cocoa

let onlyPID = env["ORCA_ANNOTATE_PID"].flatMap { pid_t($0) }                // trials: watch just this Orca and no other

func after(_ s: Double, _ run: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: run) }

enum Clipboard {
    static let board = NSPasteboard.general

    /// nil when macOS would ask you before letting it read; then nothing is put back afterwards.
    static func save() -> [NSPasteboardItem]? {
        // NSPasteboard.accessBehavior, read by name so that older Xcode versions can build this: 1 asks, 3 always denies.
        if #available(macOS 15.4, *), let how = board.value(forKey: "accessBehavior") as? Int, how == 1 || how == 3 { return nil }
        return (board.pasteboardItems ?? []).map { old in
            let new = NSPasteboardItem()
            for t in old.types { if let d = old.data(forType: t) { new.setData(d, forType: t) } }
            return new
        }
    }

    private static func put(_ item: NSPasteboardItem) -> Int {
        board.clearContents()
        board.writeObjects([item])
        return board.changeCount
    }

    static func put(text: String) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        _ = put(item)
    }

    /// A file, as ⌘C in Finder does. It is there for a moment only, so clipboard managers are told to skip it.
    static func put(file: URL) -> Int {
        let item = NSPasteboardItem()
        item.setString(file.absoluteString, forType: .fileURL)
        item.setString("", forType: .init("org.nspasteboard.TransientType"))
        return put(item)
    }

    static func restore(_ items: [NSPasteboardItem]?, ifStill mark: Int) {
        guard let items, board.changeCount == mark else { return }
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}

final class Controller: NSObject, NSApplicationDelegate {
    let pill = Pill(), card = Card(), peek = Peek()
    private(set) var reader: Reader?
    private var owner: DispatchSourceProcess?
    private var monitors: [Any?] = [], hover: Any?
    private var dragged = false, above = true
    private var awake: Date?                                // since when Orca's page is readable; nil while it is not
    private var turn = 0                                    // one more with every press, so answers to earlier ones are dropped
    private var early: Selection?, earlyRead = Date()       // what was read while still dragging
    private var chat: Bool?                                 // is there a message box below; asked once per press
    private(set) var picked: Selection?
    private var watch: Timer?
    private var moved = Date(), resting = false, peeked = CGRect.zero
    #if TESTING
    private(set) var shownAt = 0.0
    private var drive: Drive?
    #endif

    func applicationDidFinishLaunching(_ n: Notification) {
        follow()
        Notes.prepare()
        card.onSave = { [weak self] in self?.save($0) }
        card.onCancel = { [weak self] in self?.closeCard() }
        card.onResize = { [weak self] in self?.placeCard() }
        waitForPermission(asked: false)
    }

    /// One helper at a time, and only as long as the plugin's worker lives (it ends when the plugin is turned off or updated, or
    /// when Orca quits).
    private func follow() {
        if onlyPID == nil, let id = Bundle.main.bundleIdentifier {
            for a in NSRunningApplication.runningApplications(withBundleIdentifier: id) where a != .current { a.terminate() }
        }
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--owner"), i + 1 < args.count, let pid = pid_t(args[i + 1]) else { return }
        owner = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        owner?.setEventHandler { exit(0) }
        owner?.resume()
        if kill(pid, 0) != 0 { exit(0) }
    }

    /// macOS asks for the accessibility permission once; the helper starts working as soon as it is given.
    private func waitForPermission(asked: Bool) {
        if AXIsProcessTrusted() {
            State.set("ready")
            listen()
            #if TESTING
            if let i = CommandLine.arguments.firstIndex(of: "--drive") {
                drive = Drive(self, CommandLine.arguments[i + 1])
                drive?.start()
            }
            #endif
            return
        }
        if !asked {
            State.set("permission")
            if env["ORCA_ANNOTATE_QUIET"] == nil { AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
        }
        after(2) { self.waitForPermission(asked: true) }
    }

    private func listen() {
        func on(_ m: NSEvent.EventTypeMask, _ run: @escaping (NSEvent) -> Void) {
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: m, handler: run))
        }
        on([.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.pressed() }
        on(.leftMouseDragged) { [weak self] _ in self?.dragging() }
        on(.leftMouseUp) { [weak self] e in self?.released(clicks: e.clickCount) }
        on(.scrollWheel) { [weak self] _ in
            self?.hidePill()
            self?.peek.orderOut(nil)
        }
        let c = NSWorkspace.shared.notificationCenter
        monitors.append(c.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.switched()
        })
        wake()
    }

    // MARK: Is Orca in front

    private func front() -> NSRunningApplication? {
        guard let a = NSWorkspace.shared.frontmostApplication, a.bundleIdentifier == "com.stablyai.orca" else { return nil }
        return onlyPID == nil || onlyPID == a.processIdentifier ? a : nil
    }

    private func mouse() -> CGPoint {
        let p = NSEvent.mouseLocation
        return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
    }

    private func wake() {
        guard let a = front() else { return }
        if reader?.pid != a.processIdentifier { reader = Reader(pid: a.processIdentifier); awake = nil }
        if awake == nil { reader?.expose(true); awake = Date() }
        followMouse(true)
    }

    /// Two minutes after Orca has left the front, its page is closed to accessibility again.
    private func doze() {
        followMouse(false)
        after(120) {
            guard self.front() == nil, self.awake != nil else { return }
            self.reader?.expose(false)
            self.awake = nil
        }
    }

    /// Another app came to the front: everything hides. A half-written comment is kept and comes back with Orca.
    private func switched() {
        hidePill()
        peek.orderOut(nil)
        guard front() != nil else {
            if card.isVisible { card.orderOut(nil) }
            return doze()
        }
        wake()
        if !card.isVisible, !card.comment.isEmpty, picked != nil {
            card.makeKeyAndOrderFront(nil)
            card.makeFirstResponder(card.field)
        }
    }

    // MARK: A selection brings up the button

    private func pressed() {
        dragged = false
        early = nil
        chat = nil
        turn += 1
        hidePill()
        peek.orderOut(nil)
        if card.isVisible, card.comment.isEmpty { closeCard() }
    }

    /// Orca reports a selection about a tenth of a second late. Reading along while you drag means it is known by the time you let
    /// go, so our button is there before Orca's own "Add to chat" can be seen.
    private func dragging() {
        dragged = true
        guard -earlyRead.timeIntervalSinceNow > 0.08, front() != nil, !card.isVisible else { return }
        early = reader?.selection()
        if let s = early { _ = inChat(s) }
        earlyRead = Date()
    }

    /// Places without a message box below, such as a Markdown preview, keep Orca's own button and get none of ours.
    private func inChat(_ s: Selection) -> Bool {
        if let chat { return chat }
        let found = reader?.composer(below: s.rect) != nil
        chat = found
        return found
    }

    private func released(clicks: Int) {
        guard dragged || clicks >= 2, front() != nil, !card.isVisible else { return }
        wake()
        let now = turn, p = mouse()
        // After a double click Orca waits half a second, as a third click may follow.
        after(clicks == 2 ? 0.4 : 0) { self.look(now, p, since: Date()) }
    }

    private func look(_ now: Int, _ p: CGPoint, since t0: Date) {
        guard now == turn, front() != nil else { return }
        let s = early ?? reader?.selection()
        early = nil
        if let s, p.y > s.rect.minY - 60, p.y < s.rect.maxY + 60 {        // farther away something else was dragged and this is an old selection
            guard inChat(s) else { return }
            picked = s
            let guess = Logic.native(mouse: p, window: s.window)
            showPill(over: guess)
            Log.add("button shown")
            after(0.12) { self.settle(now) }
            after(0.12) { self.closeNative(now, at: CGPoint(x: guess.midX, y: guess.midY)) }
        } else if -t0.timeIntervalSinceNow < 0.8 || -(awake?.timeIntervalSinceNow ?? 0) < 4 {
            after(0.04) { self.look(now, p, since: t0) }
        }
    }

    private func settle(_ now: Int) {
        guard now == turn, pill.isVisible else { return }
        if let s = reader?.selection() { picked = s } else { hidePill() }
    }

    /// Orca's own button is covered by now. Once it is up, Orca is made to close it, so it does not turn up again on scrolling.
    private func closeNative(_ now: Int, at p: CGPoint, tries: Int = 8) {
        guard now == turn, let r = reader else { return }
        if r.addToChat(at: p) {
            r.closeAddToChat()
            Log.add("Orca's own button closed")
        } else if tries > 0 { after(0.08) { self.closeNative(now, at: p, tries: tries - 1) } }
    }

    private func showPill(over native: CGRect) {
        let size = pill.fill(Words.button, symbol: "plus.bubble") { [weak self] in self?.openCard() }
        let r = Logic.pill(over: native, size: size)
        pill.place(r.origin, r.size)
        pill.orderFrontRegardless()
        #if TESTING
        shownAt = Date().timeIntervalSince1970 * 1000
        #endif
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.pill.isVisible else { return }
            if self.front() == nil || self.reader?.selection()?.text != self.picked?.text { self.hidePill() }
        }
    }

    private func hidePill() {
        watch?.invalidate()
        watch = nil
        if pill.isVisible { pill.orderOut(nil) }
    }

    // MARK: The box

    private func openCard() {
        guard let s = picked else { return }
        hidePill()
        card.open(quote: Logic.clipped(s.text))
        above = Logic.card(selection: s.rect, size: card.measure(), window: s.window).above
        placeCard()
        card.makeKeyAndOrderFront(nil)
        card.makeFirstResponder(card.field)
        Log.add("box opened")
    }

    private func placeCard() {
        guard let s = picked else { return }
        let size = card.measure()
        card.place(Logic.card(selection: s.rect, size: size, window: s.window, side: above).origin, size)
    }

    private func closeCard() { card.orderOut(nil) }

    // MARK: Into the message box

    private func save(_ said: String) {
        guard let s = picked, let r = reader else { return }
        card.orderOut(nil)                                  // gives the keyboard back to Orca
        after(0.08) { self.insert(said, s, r) }
    }

    /// The note is saved as a file and pasted; Orca turns a pasted file into a tag by itself.
    private func insert(_ said: String, _ s: Selection, _ r: Reader) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == r.pid, let box = r.composer(below: s.rect) else {
            return missed(said, s, why: "no message box")
        }
        guard let file = try? Notes.save(quote: s.text, comment: said) else { return missed(said, s, why: "could not write the note") }
        Reader.focusEnd(box)
        let old = Clipboard.save(), mark = Clipboard.put(file: file)
        after(0.06) {
            self.pressPaste(r.pid)
            self.check(box, file.lastPathComponent, said, s, old, mark, tries: 25)
        }
    }

    private func pressPaste(_ pid: pid_t) {
        let from = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: from, virtualKey: 9, keyDown: down)      // 9 is V
            e?.flags = .maskCommand
            e?.postToPid(pid)
        }
    }

    private func check(_ box: AXUIElement, _ name: String, _ said: String, _ s: Selection, _ old: [NSPasteboardItem]?, _ mark: Int, tries: Int) {
        after(0.1) {
            if Reader.value(box).contains(name) {
                self.card.field.string = ""
                after(0.2) { Clipboard.restore(old, ifStill: mark) }
                self.followMouse(true)
                Log.add("tag added")
            } else if tries > 0 {
                self.check(box, name, said, s, old, mark, tries: tries - 1)
            } else { self.missed(said, s, why: "the tag did not appear") }
        }
    }

    /// No tag (a question is open in its place, or the chat runs on another machine): the note stays on the clipboard as text, and
    /// a line where you were says so.
    private func missed(_ said: String, _ s: Selection, why: String) {
        Log.add("not added: \(why)")
        Clipboard.put(text: Logic.plain(quote: s.text, comment: said))
        card.field.string = ""
        let size = pill.fill(Words.missed, symbol: "exclamationmark.bubble", press: nil)
        pill.place(Logic.card(selection: s.rect, size: size, window: s.window).origin, size)
        pill.orderFrontRegardless()
        let now = turn
        after(5) { if now == self.turn { self.hidePill() } }
    }

    // MARK: Reading a tag

    /// The pointer is followed only while Orca is in front and there are notes to show.
    private func followMouse(_ on: Bool) {
        if on, hover == nil, Notes.any {
            hover = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.mouseMoved() }
        } else if !on, let h = hover {
            NSEvent.removeMonitor(h)
            hover = nil
        }
    }

    private func mouseMoved() {
        moved = Date()
        if peek.isVisible, !peeked.contains(mouse()) { peek.orderOut(nil) }
        if !resting { resting = true; rest() }
    }

    /// Looks at what is under the pointer only after it has been still for 0.2 seconds.
    private func rest() {
        after(0.2) {
            if -self.moved.timeIntervalSinceNow < 0.18 { return self.rest() }
            self.resting = false
            self.showNote(tries: 2)
        }
    }

    private func showNote(tries: Int) {
        guard front() != nil, !card.isVisible, !pill.isVisible, !peek.isVisible, let r = reader else { return }
        guard let t = r.tag(at: mouse()), let n = Notes.read(t.name) else {
            let still = moved                               // the first answer is often a stale one, so ask again
            if tries > 0 { after(0.1) { if self.moved == still { self.showNote(tries: tries - 1) } } }
            return
        }
        peeked = t.rect.insetBy(dx: -3, dy: -3)
        let size = peek.fill(quote: n.quote, comment: n.comment)
        peek.place(Logic.card(selection: t.rect, size: size, window: r.window().map(Reader.frame) ?? t.rect).origin, size)
        peek.orderFrontRegardless()
        Log.add("note shown")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
#if TESTING
if let i = CommandLine.arguments.firstIndex(of: "--shot"), i + 1 < CommandLine.arguments.count {
    Shots.write(to: CommandLine.arguments[i + 1])
    exit(0)
}
#endif
let controller = Controller()
app.delegate = controller
app.run()
