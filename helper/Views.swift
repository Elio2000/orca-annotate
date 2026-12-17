// What appears on screen: the button next to a selection, the box to write in, the preview when the pointer rests on a tag.
import Cocoa

private func hex(_ light: UInt32, _ dark: UInt32) -> NSColor {                    // 0xRRGGBBAA
    func c(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 24 & 255) / 255, green: CGFloat(v >> 16 & 255) / 255,
                blue: CGFloat(v >> 8 & 255) / 255, alpha: CGFloat(v & 255) / 255)
    }
    return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark) : c(light) }
}

enum Paint {
    static let surface = hex(0xFFFFFFFF, 0x303030FF), border = hex(0x00000014, 0xFFFFFF1A), bar = hex(0x00000029, 0xFFFFFF33)
    static let text = hex(0x000000E6, 0xFFFFFFED), soft = hex(0x00000099, 0xFFFFFF91), faint = hex(0x00000089, 0xFFFFFF74)
    static let hover = hex(0x0000000D, 0xFFFFFF13)
}

class Surface: NSView {
    var radius: CGFloat = 12
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = Paint.surface.cgColor
        layer?.borderColor = Paint.border.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
    }
    init() { super.init(frame: .zero); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
}

/// The line to the left of a quote.
final class Bar: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Paint.bar.cgColor }
    init() { super.init(frame: .zero); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
}

final class Tap: NSView {
    var action: (() -> Void)?
    var enabled = true { didSet { alphaValue = enabled ? 1 : 0.4 } }
    private var over = false { didSet { needsDisplay = true } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ r: NSRect) {
        guard over, enabled else { return }
        Paint.hover.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { over = true }
    override func mouseExited(with event: NSEvent) { over = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if enabled, bounds.contains(convert(event.locationInWindow, from: nil)) { action?() }
    }
}

/// A window that floats above Orca without taking its place in front.
class Floating: NSPanel {
    let surface = Surface()
    var takesKeys: Bool { false }
    override var canBecomeKey: Bool { takesKeys }
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        contentView = surface
    }

    /// `topLeft` in screen coordinates with the origin at the top left.
    func place(_ topLeft: CGPoint, _ size: CGSize) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        setFrame(NSRect(x: topLeft.x, y: top - topLeft.y - size.height, width: size.width, height: size.height), display: true)
        invalidateShadow()
    }
}

/// The button next to a selection; also used for a one-line message.
final class Pill: Floating {
    private let tap = Tap(), icon = NSImageView(), label = NSTextField(labelWithString: "")

    override init() {
        super.init()
        surface.radius = 8                                    // as Orca's own button, so its corners stay covered
        icon.contentTintColor = Paint.text
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = Paint.text
        surface.addSubview(tap)
        tap.addSubview(icon)
        tap.addSubview(label)
    }

    /// Fills it in and returns the size it needs.
    func fill(_ text: String, symbol: String, press: (() -> Void)?) -> CGSize {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11.5, weight: .medium))
        label.stringValue = text
        label.sizeToFit()
        tap.action = press
        return CGSize(width: label.frame.width + 14 + 5 + 8 * 2 + 6, height: 30)
    }

    override func place(_ topLeft: CGPoint, _ size: CGSize) {
        tap.frame = NSRect(x: 3, y: 3, width: size.width - 6, height: size.height - 6)
        let x = ((tap.frame.width - 14 - 5 - label.frame.width) / 2).rounded()
        icon.frame = NSRect(x: x, y: (tap.frame.height - 14) / 2, width: 14, height: 14)
        label.frame.origin = CGPoint(x: x + 14 + 5, y: (tap.frame.height - label.frame.height) / 2)
        super.place(topLeft, size)
    }
}

private func quoteLabel(_ lines: Int) -> NSTextField {
    let f = NSTextField(wrappingLabelWithString: "")
    f.font = .systemFont(ofSize: 13)
    f.textColor = Paint.soft
    f.maximumNumberOfLines = lines
    f.lineBreakMode = .byCharWrapping
    f.cell?.truncatesLastVisibleLine = true
    f.isSelectable = false
    return f
}

/// English breaks between words, Chinese and Japanese between any two characters.
private func show(_ s: String, in f: NSTextField) {
    f.stringValue = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    f.lineBreakMode = f.stringValue.unicodeScalars.contains { $0.value >= 0x2E80 && $0.value < 0xD7B0 } ? .byCharWrapping : .byWordWrapping
    f.cell?.truncatesLastVisibleLine = true
}

/// Quote (four lines at most) and comment of the tag under the pointer. Clicks go through it to Orca.
final class Peek: Floating {
    private let bar = Bar(), quote = quoteLabel(4), said = NSTextField(wrappingLabelWithString: "")

    override init() {
        super.init()
        ignoresMouseEvents = true
        said.font = .systemFont(ofSize: 14)
        said.textColor = Paint.text
        said.maximumNumberOfLines = 16
        said.cell?.truncatesLastVisibleLine = true
        said.isSelectable = false
        [bar, quote, said].forEach(surface.addSubview)
    }

    func fill(quote q: String, comment: String) -> CGSize {
        show(q, in: quote)
        said.stringValue = comment
        func fit(_ f: NSTextField, _ w: CGFloat) -> NSSize { f.sizeThatFits(NSSize(width: w, height: 1e4)) }
        let x: CGFloat = 16, y: CGFloat = 10, most = Card.width - x * 2
        let wide = min(most, max(fit(quote, 1e4).width + 10, fit(said, 1e4).width).rounded(.up) + 1)
        let top = fit(quote, wide - 10).height, low = fit(said, wide).height
        bar.frame = NSRect(x: x, y: y + 1, width: 2, height: top - 2)
        quote.frame = NSRect(x: x + 10, y: y, width: wide - 10, height: top)
        said.frame = NSRect(x: x - 2, y: y + top + 6, width: wide + 4, height: low)      // a label is inset by 2; this lines it up with the bar
        return CGSize(width: wide + x * 2, height: y + top + 6 + low + y)
    }
}

/// Where the comment is written. Knows ⌘C, ⌘V and friends itself, as the helper has no menu bar.
final class Field: NSTextView {
    override func draw(_ r: NSRect) {
        super.draw(r)
        guard string.isEmpty, !hasMarkedText() else { return }
        var look = typingAttributes
        look[.foregroundColor] = Paint.faint
        (Words.hint as NSString).draw(with: bounds.offsetBy(dx: textContainerInset.width, dy: textContainerInset.height),
                                      options: .usesLineFragmentOrigin, attributes: look)
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .option, .control]) == .command else { return super.performKeyEquivalent(with: e) }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "v": pasteAsPlainText(nil)
        case "c": copy(nil)
        case "x": cut(nil)
        case "a": selectAll(nil)
        case "z": e.modifierFlags.contains(.shift) ? undoManager?.redo() : undoManager?.undo()
        default: return super.performKeyEquivalent(with: e)
        }
        return true
    }
}

/// The box: the quote (two lines at most) above, the comment below it, growing to eight lines.
final class Card: Floating, NSTextViewDelegate {
    static let width: CGFloat = 320
    private let padX: CGFloat = 16, padY: CGFloat = 10, line: CGFloat = 20, button: CGFloat = 24
    private let bar = Bar(), quote = quoteLabel(2)
    private let scroll = NSScrollView(), save = Tap(), arrow = NSImageView()
    let field: Field
    var onSave: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var onResize: (() -> Void)?
    override var takesKeys: Bool { true }

    override init() {
        let store = NSTextStorage(), layout = NSLayoutManager(), box = NSTextContainer(size: NSSize(width: 100, height: 1e6))
        store.addLayoutManager(layout)
        layout.addTextContainer(box)
        box.widthTracksTextView = true
        box.lineFragmentPadding = 0
        field = Field(frame: .zero, textContainer: box)
        super.init()
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = line
        para.maximumLineHeight = line
        field.font = .systemFont(ofSize: 14)
        field.textColor = Paint.text
        field.insertionPointColor = Paint.text
        field.defaultParagraphStyle = para
        field.typingAttributes = [.font: field.font!, .foregroundColor: Paint.text, .paragraphStyle: para]
        field.drawsBackground = false
        field.isRichText = false
        field.allowsUndo = true
        field.isVerticallyResizable = true
        field.autoresizingMask = [.width]
        field.textContainerInset = NSSize(width: 0, height: 2)
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.delegate = self
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = field
        arrow.image = NSImage(systemSymbolName: "return", accessibilityDescription: Words.save)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        arrow.contentTintColor = Paint.soft
        save.toolTip = Words.save
        save.action = { [weak self] in self?.commit() }
        save.addSubview(arrow)
        [bar, quote, scroll, save].forEach(surface.addSubview)
    }

    var comment: String { field.string.trimmingCharacters(in: .whitespacesAndNewlines) }

    func open(quote text: String) {
        show(text, in: quote)
        field.string = ""
        field.undoManager?.removeAllActions()
        save.enabled = false
        measure()
    }

    /// Lays it out for its content and returns the size it needs.
    @discardableResult
    func measure() -> CGSize {
        let inner = Card.width - padX * 2
        let tall = quote.sizeThatFits(NSSize(width: inner - 10, height: 200)).height
        quote.frame = NSRect(x: padX + 10, y: padY, width: inner - 10, height: tall)
        bar.frame = NSRect(x: padX, y: padY + 1, width: 2, height: tall - 2)
        let wide = inner - button - 4
        field.frame.size.width = wide
        field.layoutManager!.ensureLayout(for: field.textContainer!)
        let used = max(line, field.layoutManager!.usedRect(for: field.textContainer!).height)
        let shown = min(used, line * 8) + 4
        let y = padY + tall + 6
        scroll.frame = NSRect(x: padX, y: y, width: wide, height: shown)
        field.frame.size.height = max(used + 4, shown)
        save.frame = NSRect(x: padX + wide + 4, y: y + shown - button, width: button, height: button)
        arrow.frame = NSRect(x: 5, y: 5, width: 14, height: 14)
        return CGSize(width: Card.width, height: y + shown + padY)
    }

    private func commit() {
        let said = comment
        if !said.isEmpty { onSave?(said) }
    }

    func textDidChange(_ n: Notification) {
        save.enabled = !comment.isEmpty
        onResize?()
        field.scrollRangeToVisible(field.selectedRange())
        field.needsDisplay = true
    }

    /// While an input method is still choosing a word, Return and Esc belong to it and never get here.
    func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.isDisjoint(with: [.shift, .option]) == false {
                v.insertNewlineIgnoringFieldEditor(nil)
            } else { commit() }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onCancel?()
            return true
        default: return false
        }
    }
}
