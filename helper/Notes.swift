// Everything kept on this Mac, all in ~/.orca-annotate: a log without any of your text, one word of state for the plugin, the notes.
import Foundation

let env = ProcessInfo.processInfo.environment
let home = URL(fileURLWithPath: env["ORCA_ANNOTATE_HOME"] ?? NSHomeDirectory() + "/.orca-annotate")

/// The few words on screen: Chinese when that is the Mac's first language, English otherwise.
enum Words {
    static let zh = Locale.preferredLanguages.first?.hasPrefix("zh") == true
    static let button = zh ? "批注" : "Annotate"
    static let hint = zh ? "写批注" : "Write a note"
    static let save = zh ? "保存批注（回车）" : "Save note (Return)"
    static let missed = zh ? "没放进输入框，已复制，按 ⌘V 粘贴" : "Not added. It is copied: press ⌘V to paste"
}

/// Which step was reached and whether it worked, never what was written.
enum Log {
    static func add(_ s: String) {
        let f = DateFormatter(), file = home.appendingPathComponent("log.txt")
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        var old = (try? Data(contentsOf: file)) ?? Data()
        if old.count > 200_000 { old = old.suffix(50_000) }
        try? (old + Data("\(f.string(from: Date())) \(s)\n".utf8)).write(to: file)
    }
}

/// The plugin's worker reads this: "ready", or "permission" while macOS has not allowed the helper yet.
enum State {
    static func set(_ word: String) {
        try? Data(word.utf8).write(to: home.appendingPathComponent("state"))
        Log.add(word)
    }
}

enum Notes {
    static let folder = home.appendingPathComponent("notes")

    static var any: Bool { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == false }

    /// Makes the folder, readable by you only, and removes notes older than 90 days.
    static func prepare() {
        let fm = FileManager.default, old = Date(timeIntervalSinceNow: -90 * 86400)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for f in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < old { try? fm.removeItem(at: f) }
        }
    }

    static func save(quote: String, comment: String) throws -> URL {
        let name = Logic.unique(Logic.title(comment, zh: Words.zh)) { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        let file = folder.appendingPathComponent(name)
        try Data(Logic.note(quote: quote, comment: comment, zh: Words.zh).utf8).write(to: file)
        return file
    }

    static func read(_ name: String) -> (quote: String, comment: String)? {
        (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)).flatMap(Logic.parse)
    }
}
