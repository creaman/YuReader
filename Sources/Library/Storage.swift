import Foundation

enum Library {
    static let identifier = "com.xueqiusoft.yureader"
    private static func folder(_ location: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: location, in: .userDomainMask)[0]
    }
    static let root = folder(.applicationSupportDirectory).appendingPathComponent(identifier, isDirectory: true)
    static let papers = root.appendingPathComponent("Papers", isDirectory: true)
    static let settings = root.appendingPathComponent("Settings", isDirectory: true)
    static let engines = root.appendingPathComponent("Engines", isDirectory: true)
    static let cache = folder(.cachesDirectory).appendingPathComponent(identifier, isDirectory: true)
    static let downloads = cache.appendingPathComponent("Wheels", isDirectory: true)
    private static let userLibrary = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
    static let logs = userLibrary.appendingPathComponent("Logs/" + identifier, isDirectory: true)
    static let tasks = root.appendingPathComponent("tasks.json")
    static let discoveryCache = cache.appendingPathComponent("Discovery",isDirectory:true)
    static let updates = cache.appendingPathComponent("Updates",isDirectory:true)
    static let clearableStorage = [downloads, logs, discoveryCache, updates]

    static let cleanupTargets = [cache, logs,
            userLibrary.appendingPathComponent("HTTPStorages/" + identifier),
            userLibrary.appendingPathComponent("HTTPStorages/" + identifier + ".binarycookies"),
            userLibrary.appendingPathComponent("WebKit/" + identifier),
            userLibrary.appendingPathComponent("Saved Application State/" + identifier + ".savedState"), root]

    static func diskSize(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileAllocatedSizeKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var size: Int64 = 0
        for case let file as URL in files {
            guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true else { continue }
            size += Int64(info.fileAllocatedSize ?? info.fileSize ?? 0)
        }
        return size
    }

    static func resetPreferences(_ defaults: UserDefaults = .standard) {
        for key in ["componentSource", "reading.notesFraction", "article.size", "sidebar.split", "discovery.listWidth", "discovery.expanded", "reading.highlightColor", "sideChat.frame", "appearance", "chat.auto", "chat.web", "chat.range", "chat.keep", "chat.rank", "chat.detail"] {
            defaults.removeObject(forKey: key)
        }
    }

    static func load<T: Decodable>(_ file: URL, fallback: T) -> T {
        guard let data = try? Data(contentsOf: file) else { return fallback }
        return (try? JSONDecoder().decode(T.self, from: data)) ?? fallback
    }

    static func save<T: Encodable>(_ object: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(object).write(to: url, options: .atomic)
    }
}
