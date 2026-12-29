import Foundation

/// A short log of what happened and when, never what you said: ~/Library/Logs/Murmur.log
enum Log {
    private static let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Murmur.log")
    private static let queue = DispatchQueue(label: "murmur.log")

    static func add(_ line: String) {
        let stamp = Date().formatted(.iso8601.time(includingFractionalSeconds: true))
        queue.async {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            if size > 200_000 { try? FileManager.default.removeItem(at: url) }
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            guard let f = try? FileHandle(forWritingTo: url) else { return }
            _ = try? f.seekToEnd()
            try? f.write(contentsOf: Data("\(stamp) \(line)\n".utf8))
            try? f.close()
        }
    }
}
