import Foundation

struct Paper: Codable, Identifiable {
    let id: String
    let title: String
    let pages: Int
    var directory: URL { Library.papers.appendingPathComponent(id) }
    var original: URL { directory.appendingPathComponent("source.pdf") }
    var translation: URL { directory.appendingPathComponent("translated.pdf") }
    var notes: URL { directory.appendingPathComponent("notes.json") }
    func checkpoint(_ id:UUID) -> URL { directory.appendingPathComponent("job-" + id.uuidString) }
    var translated: Bool { FileManager.default.fileExists(atPath: translation.path) }
}

struct Shelf: Identifiable, Codable {
    var id = UUID().uuidString
    var name: String
    var members = Set<String>()
}

struct Organizer: Codable {
    var groups = [Shelf]()
    var stars = Set<String>()
    // Newest first. Older catalogs have no reading list.
    var later: [String]?

    @discardableResult
    mutating func saveForLater(_ id: String) -> Bool {
        guard later?.contains(id) != true else { return false }
        if later == nil { later = [] }
        later?.insert(id, at: 0)
        return true
    }

    var unread: Set<String>?
}

// A paper has one content-derived ID across the library and all its groups.
struct PaperImport {
    private(set) var papers: [Paper]
    private(set) var organizer: Organizer
    private(set) var added = 0
    private(set) var reused = 0
    private(set) var updatedGroups = false
    private(set) var selected: String?
    private var byID: [String: Paper]
    let destination: String
    private let saveForLater: Bool

    init(papers: [Paper], organizer: Organizer, destination: String, saveForLater: Bool = false) {
        self.papers = papers
        self.organizer = organizer
        self.byID = Dictionary(papers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.destination = destination
        self.saveForLater = saveForLater || destination == "later"
    }

    mutating func insert(_ item: Paper) {
        if byID[item.id] == nil {
            byID[item.id] = item
            papers.insert(item, at: 0)
            if organizer.unread == nil { organizer.unread = [] }
            organizer.unread?.insert(item.id)
            updatedGroups = true
            added += 1
        } else {
            reused += 1
        }
        selected = item.id
        if saveForLater && organizer.saveForLater(item.id) { updatedGroups = true }
        if destination == "stars" {
            if organizer.stars.insert(item.id).inserted { updatedGroups = true }
        } else if let i = organizer.groups.firstIndex(where: { $0.id == destination }) {
            if organizer.groups[i].members.insert(item.id).inserted { updatedGroups = true }
        }
    }
}

extension PaperImport {
    static func pdfs(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "pdf" && seen.insert($0.standardizedFileURL).inserted }
    }

    static func label(_ id: String, in organizer: Organizer) -> String {
        if id == "knowledge" { return "知识库" }
        if id == "later" { return "稍后阅读" }
        if id == "stars" { return "我的收藏" }
        return organizer.groups.first { $0.id == id }?.name ?? "全部论文"
    }
}

extension Organizer {
    func contains(_ id: String, in scope: String, indexed: @autoclosure () -> Bool) -> Bool {
        switch scope {
        case "all": return true
        case "knowledge": return indexed()
        case "later": return later?.contains(id) == true
        case "stars": return stars.contains(id)
        case "loose": return !groups.contains { $0.members.contains(id) }
        default: return groups.first { $0.id == scope }?.members.contains(id) == true
        }
    }
}

enum LibrarySelection: Equatable {
    case welcome, idle, reading(String)

    static func resolve(_ candidate: String?, papers: [Paper]) -> Self {
        guard !papers.isEmpty else { return .welcome }
        guard let id = candidate, papers.contains(where: { $0.id == id }) else { return .idle }
        return .reading(id)
    }

    static func highlighted(_ current: String?, in results: [Paper]) -> String? {
        guard let current, results.contains(where: { $0.id == current }) else { return nil }
        return current
    }
}
