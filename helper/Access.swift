// Reads Orca through macOS' accessibility interface: the selected text and where it is, the chat's message box, and whether the
// thing under the pointer is one of our tags. Nothing else is read.
import ApplicationServices
import Cocoa

struct Selection {
    let text: String
    let rect: CGRect        // screen coordinates, origin at the top left
    let window: CGRect
}

final class Reader {
    let pid: pid_t
    private let app: AXUIElement

    init(pid: pid_t) {
        self.pid = pid
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
    }

    /// Orca hides its page from accessibility until asked, and needs about two seconds after that, so this is switched on when
    /// Orca comes to the front and off again a while after it has left.
    func expose(_ on: Bool) {
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, on as CFBoolean)
    }

    // MARK: Values

    static func get(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = get(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func ask(_ e: AXUIElement, _ name: String, _ arg: AnyObject) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyParameterizedAttributeValue(e, name as CFString, arg, &v) == .success ? v : nil
    }

    static func rect(_ v: AnyObject?) -> CGRect? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        return AXValueGetValue(v as! AXValue, .cgRect, &r) ? r : nil
    }

    static func frame(_ e: AXUIElement) -> CGRect { rect(get(e, "AXFrame")) ?? .zero }

    static func role(_ e: AXUIElement) -> String { get(e, "AXRole") as? String ?? "" }

    static func name(_ e: AXUIElement) -> String {
        for k in ["AXTitle", "AXDescription", "AXValue"] { if let s = get(e, k) as? String, !s.isEmpty { return s } }
        return ""
    }

    static func focus(_ e: AXUIElement) { AXUIElementSetAttributeValue(e, "AXFocused" as CFString, kCFBooleanTrue) }

    // MARK: The window and its page

    func window() -> AXUIElement? { Reader.element(app, "AXFocusedWindow") ?? Reader.element(app, "AXMainWindow") }

    private func page() -> AXUIElement? {
        guard let w = window() else { return nil }
        var level = [w]
        for _ in 0 ..< 12 {
            if let hit = level.first(where: { Reader.role($0) == "AXWebArea" }) { return hit }
            level = level.flatMap { (Reader.get($0, "AXChildren") as? [AXUIElement]) ?? [] }
            if level.isEmpty || level.count > 400 { return nil }
        }
        return nil
    }

    /// The selected text; nothing when it is only space or inside a text field.
    func selection() -> Selection? {
        guard let page = page(), let range = Reader.get(page, "AXSelectedTextMarkerRange"),
              let text = Reader.ask(page, "AXStringForTextMarkerRange", range) as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        for end in ["AXStartTextMarkerForTextMarkerRange", "AXEndTextMarkerForTextMarkerRange"] {
            if let m = Reader.ask(page, end, range), let e = Reader.ask(page, "AXUIElementForTextMarker", m),
               CFGetTypeID(e) == AXUIElementGetTypeID(), editable(e as! AXUIElement) { return nil }
        }
        guard let box = Reader.rect(Reader.ask(page, "AXBoundsForTextMarkerRange", range)), box.width > 0 else { return nil }
        let frame = window().map(Reader.frame) ?? Reader.frame(page)
        let seen = box.intersection(frame)
        return Selection(text: text, rect: seen.isNull ? box : seen, window: frame)
    }

    private func editable(_ from: AXUIElement) -> Bool {
        var e: AXUIElement? = from
        for _ in 0 ..< 12 {
            guard let x = e else { return false }
            let r = Reader.role(x)
            if r == "AXTextArea" || r == "AXTextField" || r == "AXComboBox" { return true }
            if r == "AXWebArea" { return false }
            e = Reader.element(x, "AXParent")
        }
        return false
    }

    private func search(_ page: AXUIElement, _ key: String, _ limit: Int) -> [AXUIElement] {
        let how: [String: Any] = ["AXDirection": "AXDirectionNext", "AXImmediateDescendantsOnly": false, "AXResultsLimit": limit,
                                  "AXSearchKey": key, "AXVisibleOnly": false]
        return (Reader.ask(page, "AXUIElementsForSearchPredicate", how as CFDictionary) as? [AXUIElement]) ?? []
    }

    // MARK: The chat's message box

    func composer(below s: CGRect) -> AXUIElement? {
        guard let page = page() else { return nil }
        let boxes = search(page, "AXTextFieldSearchKey", 40).filter { Reader.role($0) == "AXTextArea" }
        return Logic.composer(boxes.map(Reader.frame), selection: s).map { boxes[$0] }
    }

    static func value(_ e: AXUIElement) -> String {
        let v = get(e, "AXValue") as? String ?? ""
        return Logic.typed(v, hints: ["AXDescription", "AXTitle", "AXPlaceholderValue"].compactMap { get(e, $0) as? String })
    }

    static func focusEnd(_ e: AXUIElement) {
        focus(e)
        var r = CFRange(location: (value(e) as NSString).length, length: 0)
        if let v = AXValueCreate(.cfRange, &r) { AXUIElementSetAttributeValue(e, "AXSelectedTextRange" as CFString, v) }
    }

    // MARK: What is under a point

    private func climb<T>(from p: CGPoint, _ look: (AXUIElement) -> T?) -> T? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &hit) == .success else { return nil }
        for _ in 0 ..< 6 {
            guard let e = hit else { return nil }
            if let found = look(e) { return found }
            hit = Reader.element(e, "AXParent")
        }
        return nil
    }

    /// Orca's own "Add to chat" is here: a pop-up one button high. Told by its shape, so it works in every language.
    func addToChat(at p: CGPoint) -> Bool {
        climb(from: p) { Reader.get($0, "AXSubrole") as? String == "AXApplicationDialog" && Reader.frame($0).height < 48 ? true : nil } ?? false
    }

    /// Makes Orca close its "Add to chat": it does when the focus goes elsewhere in the page, and the selection stays. The page's
    /// first button borrows the focus for a moment, then it goes back to where it was.
    func closeAddToChat() {
        guard let page = page(), let was = Reader.element(app, "AXFocusedUIElement"),
              let other = search(page, "AXButtonSearchKey", 12).first(where: { Reader.get($0, "AXEnabled") as? Bool ?? true && Reader.frame($0).width > 0 }) else { return }
        Reader.focus(other)
        after(0.05) { Reader.focus(was) }
    }

    /// One of our tags: in the message box, or the card in a sent message.
    func tag(at p: CGPoint) -> (name: String, rect: CGRect)? {
        climb(from: p) { e in Logic.noteName(Reader.name(e)).map { ($0, Reader.frame(e)) } }
    }
}
