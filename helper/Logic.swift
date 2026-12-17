// Rules that do not touch the system: what a note says, what its file is called, where things go on screen.
// test/logic.test.mjs checks this file on its own.
import CoreGraphics
import Foundation

enum Logic {
    static let quoteLimit = 1500
    static let gap: CGFloat = 8

    static func clipped(_ text: String) -> String {
        let t = text.replacingOccurrences(of: "\u{00a0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count <= quoteLimit ? t : String(t.prefix(quoteLimit - 1)) + "…"
    }

    private static func quoted(_ text: String) -> String {
        clipped(text).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}"))
            .map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? ">" : "> " + $0 }.joined(separator: "\n")
    }

    private static func tidy(_ comment: String) -> String {
        var said = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        while said.contains("\n\n\n") { said = said.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return said
    }

    /// Left on the clipboard when the tag cannot be added: the quote, an empty line, the comment.
    static func plain(quote: String, comment: String) -> String { quoted(quote) + "\n\n" + tidy(comment) + "\n\n" }

    // MARK: A note is a small file. Pasted into the message box Orca shows it as a tag; the agent reads it when the message arrives.

    private static func frame(_ zh: Bool) -> (opening: String, middle: String) {
        zh ? ("我在对话里选中了这一段：\n\n", "\n\n我的批注：\n\n") : ("I selected this passage in our chat:\n\n", "\n\nMy note:\n\n")
    }

    static func note(quote: String, comment: String, zh: Bool) -> String {
        let f = frame(zh)
        return f.opening + quoted(quote) + f.middle + tidy(comment) + "\n"
    }

    /// Back from the file to quote and comment, for the preview on hover.
    static func parse(_ note: String) -> (quote: String, comment: String)? {
        for f in [frame(true), frame(false)] {
            guard note.hasPrefix(f.opening), let cut = note.range(of: f.middle) else { continue }
            let quote = note[..<cut.lowerBound].dropFirst(f.opening.count).split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.hasPrefix("> ") ? String($0.dropFirst(2)) : "" }.joined(separator: "\n")
            return (quote, note[cut.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func prefix(_ zh: Bool) -> String { zh ? "批注 " : "Note - " }

    /// What the tag says, which is also the file name: the start of the comment, at most 32 columns (a Chinese character takes two).
    static func title(_ comment: String, zh: Bool) -> String {
        var out = "", room = 32
        for c in comment.split(whereSeparator: \.isWhitespace).joined(separator: " ") {
            guard let u = c.unicodeScalars.first, !CharacterSet.controlCharacters.contains(u) else { continue }
            let wide = c.isASCII ? 1 : 2
            if wide > room { out += "…"; break }
            // These would break the path or the @ reference to it, so they become their full-width twins.
            out.append(#"/\:"`@#"#.contains(c) ? Character(Unicode.Scalar(u.value + 0xFEE0)!) : c)
            room -= wide
        }
        return prefix(zh) + out
    }

    static func unique(_ title: String, taken: (String) -> Bool) -> String {
        var name = title + ".md", n = 2
        while taken(name) { name = "\(title) \(n).md"; n += 1 }
        return name
    }

    /// The accessible name of a tag back to its file name: "File: Note - ….md" in the message box, "Open file: Note - ….md MD" on the
    /// card in the sent message. Orca's own words around it differ by language and are ignored.
    static func noteName(_ label: String) -> String? {
        for zh in [true, false] {
            guard let from = label.range(of: prefix(zh)) else { continue }
            var name = String(label[from.lowerBound...])
            if name.hasSuffix(" MD") { name.removeLast(3) }
            if name.hasSuffix(".md"), !name.contains(where: { $0 == "/" || $0 == "\"" || $0.isNewline }) { return name }
        }
        return nil
    }

    // MARK: Places on screen (origin at the top left, y grows downwards)

    /// Where Orca puts its own "Add to chat": left edge at the pointer, bottom 6 above it, below the pointer when there is no
    /// room above, never closer than 8 to the window's edge.
    static func native(mouse p: CGPoint, window w: CGRect) -> CGRect {
        let size = CGSize(width: 104, height: 31), top = p.y - 6 - size.height       // a little wider than it is in English and Chinese
        return CGRect(origin: CGPoint(x: min(max(p.x, w.minX + gap), w.maxX - gap - size.width), y: top < w.minY + gap ? p.y + 6 : top), size: size)
    }

    /// Our button covers it completely.
    static func pill(over n: CGRect, size: CGSize) -> CGRect {
        let all = n.insetBy(dx: -1, dy: -1).integral
        return CGRect(x: all.minX, y: all.minY, width: max(all.width, size.width.rounded(.up)), height: max(all.height, size.height.rounded(.up)))
    }

    /// The box sits centred above the selection, below it when there is no room above, always inside Orca's window.
    /// Once open, `side` keeps it on the side it opened on, so it does not jump while it grows.
    static func card(selection s: CGRect, size: CGSize, window w: CGRect, side: Bool? = nil) -> (origin: CGPoint, above: Bool) {
        let top = s.minY - w.minY - gap * 2, bottom = w.maxY - s.maxY - gap * 2
        let above = side ?? (top >= size.height || top >= bottom)
        let x = min(max(s.midX - size.width / 2, w.minX + gap), w.maxX - size.width - gap)
        let y = above ? s.minY - gap - size.height : s.maxY + gap
        return (CGPoint(x: x.rounded(), y: min(max(y, w.minY + gap), w.maxY - size.height - gap).rounded()), above)
    }

    /// Which text box is the chat's: in the selection's column, wide enough, the lowest one.
    static func composer(_ boxes: [CGRect], selection s: CGRect) -> Int? {
        let fit = boxes.indices.filter { boxes[$0].width >= 160 && boxes[$0].minX < s.maxX && boxes[$0].maxX > s.minX }
        return fit.max { boxes[$0].minY < boxes[$1].minY }
    }

    /// An empty message box reports its hint as its content; that counts as empty.
    static func typed(_ value: String, hints: [String]) -> String {
        let bare = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return hints.contains { !bare($0).isEmpty && bare($0) == bare(value) } ? "" : value
    }
}
