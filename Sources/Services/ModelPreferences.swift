import Foundation

struct ReaderError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Connection: Identifiable, Codable, Equatable {
    var id = UUID()
    var provider = ModelProvider.custom
    var name = ""
    var sealedKey: Data?
    var address = ""

    static func preset(_ provider:ModelProvider) -> Self {
        Connection(provider:provider,name:provider.title,address:provider.address)
    }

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
    var model = ""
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
        connections = []
        roles = [:]
    }

    mutating func addService(_ provider:ModelProvider) {
        let service = Connection.preset(provider)
        connections.append(service)
        if connections.count == 1 {
            for role in Purpose.allCases { assign(role,to:service.id) }
        }
    }

    func spec(_ role: Purpose) -> BindingSpec {
        let base = roles[.reading] ?? BindingSpec(connection: connections.first?.id ?? UUID())
        let item = roles[role] ?? BindingSpec(connection:base.connection)
        return item.follows ? base : item
    }

    mutating func assign(_ role:Purpose,to id:UUID) {
        guard let provider = connection(id)?.provider else { return }
        let choices = role == .embedding ? provider.embeddings : provider.textModels
        roles[role] = BindingSpec(connection:id,model:choices.first ?? "",follows:roles[role]?.follows ?? (role == .vision || role == .translating))
    }

    mutating func changeProvider(_ id:UUID,to provider:ModelProvider) {
        guard let old = connection(id),old.provider != provider else {return}
        updateConnection(id) {
            $0.provider = provider
            if old.name == old.provider.title || old.name.isEmpty { $0.name = provider.title }
            $0.address = provider.address
            $0.sealedKey = nil
        }
        for role in Purpose.allCases where roles[role]?.connection == id { assign(role,to:id) }
    }

    // A retiring SwiftUI text field may still read or commit after its row was removed.
    func connection(_ id: UUID) -> Connection? {
        connections.first { $0.id == id }
    }

    mutating func updateConnection(_ id: UUID, _ edit: (inout Connection) -> Void) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        edit(&connections[index])
    }

    mutating func removeConnection(_ id: UUID, replacingWith replacement: UUID?) -> Bool {
        guard let replacement else {
            guard connections.count == 1, connections.first?.id == id else { return false }
            connections.removeAll()
            roles.removeAll()
            return true
        }
        guard id != replacement, connection(replacement) != nil,
              let index = connections.firstIndex(where: { $0.id == id }) else { return false }
        for role in Purpose.allCases where roles[role]?.connection == id {
            assign(role,to:replacement)
        }
        connections.remove(at: index)
        return true
    }
}
