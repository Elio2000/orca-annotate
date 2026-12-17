// Trials only: draws pieces of the interface to PNG files without selecting anything.
//   "Annotate Replies.app/Contents/MacOS/annotate" --shot <folder> [-AppleLanguages "(zh-Hans)"]
// <folder>/shots.json lists them: [{"name": "a", "kind": "button" | "box" | "preview" | "missed", "quote": "…", "comment": "…", "dark": false}]
import Cocoa

enum Shots {
    static func write(to folder: String) {
        let list = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: folder + "/shots.json"))) as! [[String: Any]]
        for s in list {
            let look: NSAppearance.Name = s["dark"] as? Bool ?? false ? .darkAqua : .aqua, quote = s["quote"] as? String ?? "", said = s["comment"] as? String ?? ""
            let window: Floating, size: CGSize
            switch s["kind"] as! String {
            case "button":
                let p = Pill()
                size = Logic.pill(over: Logic.native(mouse: CGPoint(x: 400, y: 400), window: CGRect(x: 0, y: 0, width: 900, height: 900)), size: p.fill(Words.button, symbol: "plus.bubble", press: {})).size
                window = p
            case "missed":
                let p = Pill()
                size = p.fill(Words.missed, symbol: "exclamationmark.bubble", press: nil)
                window = p
            case "preview":
                let p = Peek()
                size = p.fill(quote: quote, comment: said)
                window = p
            default:
                let c = Card()
                c.open(quote: quote)
                c.field.string = said
                c.textDidChange(Notification(name: NSText.didChangeNotification))
                size = c.measure()
                window = c
            }
            window.appearance = NSAppearance(named: look)
            window.place(.zero, size)
            window.surface.layoutSubtreeIfNeeded()
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = size
            window.surface.cacheDisplay(in: window.surface.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(s["name"] as! String).png"))
        }
    }
}
