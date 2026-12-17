// Trials only, never part of the helper you install: moves the real mouse and keyboard through a list of steps and writes down what
// it saw. It acts on the Orca named by ORCA_ANNOTATE_PID alone, and stops at once when that is not in front or someone else moves
// the mouse.
import Carbon
import Cocoa

final class Drive {
    private let c: Controller, plan: [[String: Any]], out: String
    private var notes: [[String: Any]] = [], at = CGPoint.zero
    private var was: TISInputSource?, hand: Any?, over = false
    private let clipboard = Clipboard.save(), before = NSWorkspace.shared.frontmostApplication       // both are put back

    init(_ c: Controller, _ path: String) {
        self.c = c
        let d = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! [String: Any]
        plan = d["steps"] as! [[String: Any]]
        out = d["out"] as! String
    }

    func start() {
        bring(onlyPID!)
        after(0.6) { self.run(0) }
        hand = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.at != .zero, !self.over else { return }
            let p = NSEvent.mouseLocation, y = NSScreen.screens[0].frame.maxY - p.y
            if hypot(p.x - self.at.x, y - self.at.y) > 60 { self.note(["stopped": "someone is using the mouse"]); self.finish() }
        }
    }

    private func bring(_ pid: pid_t) { AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXFrontmost" as CFString, kCFBooleanTrue) }
    private func note(_ d: [String: Any]) { notes.append(d) }
    private func now() -> Double { Date().timeIntervalSince1970 * 1000 }
    private func rect(_ w: NSWindow) -> [CGFloat] {
        let f = w.frame
        return [f.minX, NSScreen.screens[0].frame.maxY - f.maxY, f.width, f.height]
    }

    private func finish() {
        guard !over else { return }
        over = true
        if let w = was { TISSelectInputSource(w) }
        Clipboard.restore(clipboard, ifStill: Clipboard.board.changeCount)
        if let b = before, b.processIdentifier != onlyPID { bring(b.processIdentifier) }
        try? JSONSerialization.data(withJSONObject: notes, options: [.prettyPrinted]).write(to: URL(fileURLWithPath: out))
        after(0.2) { exit(0) }
    }

    private func mouse(_ t: CGEventType, _ p: CGPoint, clicks: Int64 = 1) {
        guard !over else { return }
        let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
        at = p
        e?.setIntegerValueField(.mouseEventClickState, value: clicks)
        e?.post(tap: .cghidEventTap)
    }

    private func press(_ k: CGKeyCode, _ flags: CGEventFlags = []) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: k, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    private func wait(_ what: String, _ w: NSWindow, shown: Bool, _ most: Double, _ then: @escaping () -> Void) {
        let t0 = now()
        func poll() {
            if w.isVisible == shown {
                note([what: shown ? rect(w) : [], "\(what)_at": now(), "\(what)_after": now() - t0])
                then()
            } else if now() - t0 > most * 1000 { note([what: "never"]); then() } else { after(0.01, poll) }
        }
        poll()
    }

    private func run(_ i: Int) {
        guard !over else { return }
        guard i < plan.count else { return finish() }
        let s = plan[i], next = { (d: Double) in after(d) { self.run(i + 1) } }
        let a = (s["at"] as? [Double] ?? []).map { CGFloat($0) }
        let front = NSWorkspace.shared.frontmostApplication
        guard front?.processIdentifier == onlyPID else {
            note(["stopped": "\(front?.localizedName ?? "?") \(front?.processIdentifier ?? 0) came to the front", "step": i])
            return finish()
        }
        switch s["do"] as! String {
        case "drag":
            let from = CGPoint(x: a[0], y: a[1]), to = CGPoint(x: a[2], y: a[3])
            mouse(.mouseMoved, from)
            after(0.05) { self.mouse(.leftMouseDown, from) }
            for k in 1 ... 12 {
                let f = CGFloat(k) / 12
                after(0.05 + 0.02 * Double(k)) { self.mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f)) }
            }
            after(0.35) { self.mouse(.leftMouseUp, to) }
            next(0.351)
        case "double":
            let p = CGPoint(x: a[0], y: a[1])
            mouse(.mouseMoved, p)
            for (n, t) in [(1, 0.05), (2, 0.15)] {
                after(t) { self.mouse(.leftMouseDown, p, clicks: Int64(n)) }
                after(t + 0.04) { self.mouse(.leftMouseUp, p, clicks: Int64(n)) }
            }
            next(0.2)
        case "button":                                        // our button comes up; press it unless told not to
            wait("button", c.pill, shown: true, 4) {
                after(0.8) {
                    self.note(["button_settled": self.rect(self.c.pill), "button_at": self.c.shownAt, "text": self.c.picked?.text ?? ""])
                    guard s["press"] as? Bool ?? true else { return next(0) }
                    let r = self.rect(self.c.pill), p = CGPoint(x: r[0] + r[2] / 2, y: r[1] + r[3] / 2)
                    self.mouse(.mouseMoved, p)
                    after(0.05) { self.mouse(.leftMouseDown, p) }
                    after(0.1) { self.mouse(.leftMouseUp, p) }
                    next(0.4)
                }
            }
        case "write":
            note(["box_at": now(), "box_open": c.card.isVisible, "box_has_keyboard": c.card.isKeyWindow])
            c.card.field.insertText(s["text"] as! String, replacementRange: c.card.field.selectedRange())
            next(0.15)
        case "key":
            press(s["name"] as! String == "escape" ? 53 : 36)
            next(s["wait"] as? Double ?? 1.2)
        case "hover":
            let p = CGPoint(x: a[0], y: a[1])
            for k in 1 ... 6 { after(0.02 * Double(k)) { self.mouse(.mouseMoved, CGPoint(x: p.x - CGFloat(6 - k), y: p.y)) } }
            after(0.13) { self.wait("preview", self.c.peek, shown: s["shown"] as? Bool ?? true, 2) { next(s["wait"] as? Double ?? 0.1) } }
        case "scroll":
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -40, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
            wait("button_gone", c.pill, shown: false, 1) { next(0.3) }
        case "input":                                         // switch the keyboard layout, and back when no id is given
            if let want = s["id"] as? String {
                was = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
                let all = TISCreateInputSourceList([kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary, false).takeRetainedValue() as! [TISInputSource]
                let hit = all.first { Unmanaged<CFString>.fromOpaque(TISGetInputSourceProperty($0, kTISPropertyInputSourceID)).takeUnretainedValue() as String == want }
                note(["input": hit.map { TISSelectInputSource($0) } ?? -1])
            } else if let w = was { TISSelectInputSource(w) }
            next(0.5)
        case "keys":
            let codes = (s["codes"] as! [Int]).map { CGKeyCode($0) }
            for (n, k) in codes.enumerated() { after(0.09 * Double(n)) { self.press(k) } }
            after(0.09 * Double(codes.count) + 0.6) {
                self.note(["field": self.c.card.field.string, "choosing": self.c.card.field.hasMarkedText(), "box_open": self.c.card.isVisible])
                next(0)
            }
        case "clipboard":
            note(["clipboard": NSPasteboard.general.string(forType: .string) ?? ""])
            next(0)
        default: next(s["s"] as? Double ?? 0.5)
        }
    }
}
