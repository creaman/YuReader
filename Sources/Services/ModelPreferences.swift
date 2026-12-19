import Foundation

struct ReaderError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Connection: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = "阿里云百炼"
    var sealedKey: Data?
    static let bailianURL = "https://dashscope.aliyuncs.com/compatible-mode/v1"
    var address = Connection.bailianURL

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名服务" : trimmed
    }

    func endpoint() throws -> URL {
        guard let url = URL(string: address), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.scheme == "https" || (url.scheme == "http" && ["localhost","127.0.0.1"].contains(host))
        else { throw ReaderError("请输入有效的 HTTPS 基础地址，含兼容接口路径。") }
        return url
    }
}

enum Purpose: String, CaseIterable, Identifiable, Codable {
    case reading = "论文解读", translating = "全文翻译", vision = "图表理解", embedding = "向量检索"
    var id: String { rawValue }
    var displayName: String { self == .reading ? "解读与问答" : rawValue }
}

struct BindingSpec: Codable, Equatable {
    var connection: UUID
    var model = "qwen4-max"
    var follows = false
}

struct Preferences: Codable, Equatable {
    var connections: [Connection]
    var roles: [Purpose: BindingSpec]
    var vision = true
    var qps = 2
    var parsing: EngineMode?
    var retrieval: EngineMode?
    var quickRerank: Bool?
    var deepRerank: Bool?
    func reorders(quick:Bool)->Bool {quick ? (quickRerank ?? false):(deepRerank ?? true)}
    var parserMode: EngineMode { parsing ?? .auto }
    var ragMode: EngineMode { retrieval ?? .auto }
    var concurrency: Int?
    init() {
        let first = Connection()
        connections = [first]
        roles = Dictionary(uniqueKeysWithValues: Purpose.allCases.map {
            ($0, BindingSpec(connection: first.id, model: $0 == .embedding ? "qwen3.7-text-embedding" : "qwen4-max", follows: $0 == .vision || $0 == .translating))
        })
    }
    func spec(_ role: Purpose) -> BindingSpec {
        let base = roles[.reading] ?? BindingSpec(connection: connections.first?.id ?? UUID())
        let item = roles[role] ?? BindingSpec(connection: base.connection, model: role == .embedding ? "qwen3.7-text-embedding" : base.model)
        return item.follows ? base : item
    }

    // A retiring SwiftUI text field may still read or commit after its row was removed.
    func connection(_ id: UUID) -> Connection? {
        connections.first { $0.id == id }
    }

    mutating func updateConnection(_ id: UUID, _ edit: (inout Connection) -> Void) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        edit(&connections[index])
    }

    mutating func removeConnection(_ id: UUID, replacingWith replacement: UUID) -> Bool {
        guard id != replacement, connection(replacement) != nil,
              let index = connections.firstIndex(where: { $0.id == id }) else { return false }
        for role in Purpose.allCases where roles[role]?.connection == id {
            roles[role]?.connection = replacement
        }
        connections.remove(at: index)
        return true
    }
}
