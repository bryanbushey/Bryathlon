import Foundation

/// A small text log in ~/Library/Logs/Bryathlon, so a problem on the bike can be looked into after the app is closed.
/// Holds device messages and gear numbers only. Starts afresh once it passes 1 MB.
final class DebugLog {
    private let url: URL
    private let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    init(_ name: String) {
        let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appending(path: "Logs/Bryathlon")
        url = folder.appending(path: "\(name).log")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if size > 1_000_000 || !FileManager.default.fileExists(atPath: url.path) { try? Data().write(to: url) }
    }

    func write(_ line: String) {
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data("\(time.string(from: Date()))  \(line)\n".utf8))
    }
}
