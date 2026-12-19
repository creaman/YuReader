import Foundation

// Only the default mode is needed to construct preferences without the retrieval engine.
enum EngineMode: String, Codable { case auto }

@main struct ServiceCardTests {
    static func main() throws {
        for address in ["http://example.org", "https://me:password@example.org", "https://example.org/?key=value", "https://example.org/#secret", "http://localhost.example.org"] {
            precondition((try? Connection(address:address).endpoint()) == nil)
        }
        for address in [Connection.bailianURL,"http://127.0.0.1:8080/v1","http://localhost:9000"] {
            precondition((try? Connection(address:address).endpoint()) != nil)
        }
        print("PASS service address restrictions and loopback")
        var incomplete = Preferences()
        incomplete.roles.removeValue(forKey:.reading)
        precondition(incomplete.spec(.translating).model=="qwen4-max")
        precondition(Purpose.allCases.first == .reading && Purpose.reading.displayName == "解读与问答")
        precondition(Purpose.reading.rawValue == "论文解读")
        var draft = Preferences()
        precondition(draft.roles[.reading]?.model=="qwen4-max")
        precondition(draft.roles[.embedding]?.model=="qwen3.7-text-embedding")
        for model in ["glm-5.3","deepseek-v4-pro","qwen4-max"] {
            var switched=draft
            switched.roles[.reading]?.model=model
            let restored=try JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(switched))
            precondition(restored.roles[.reading]?.model==model)
            precondition(restored.roles[.embedding]==draft.roles[.embedding])
        }
        print("PASS default model and independent text model switching")
        precondition(!draft.reorders(quick:true) && draft.reorders(quick:false))
        draft.quickRerank=true
        draft.deepRerank=false
        let rerankSettings=try JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(draft))
        precondition(rerankSettings.reorders(quick:true) && !rerankSettings.reorders(quick:false))
        print("PASS independent rerank defaults and persistent overrides")
        let first = draft.connections[0]
        for _ in 0..<100 {
            let blank = Connection(name: "", address: "")
            draft.connections.append(blank)
            precondition(draft.removeConnection(blank.id, replacingWith: first.id))
            // Simulate a text field finishing its edit after the card has disappeared.
            precondition(draft.connection(blank.id) == nil)
            draft.updateConnection(blank.id) { _ in preconditionFailure("stale edit accepted") }
            precondition(!draft.removeConnection(blank.id, replacingWith: first.id))
            precondition(draft.connections == [first])
        }
        let middle = Connection(name: "中间")
        let last = Connection(name: "末尾", sealedKey: Data([1,2,3]))
        draft.connections += [middle, last]
        draft.roles[.embedding]?.connection = middle.id
        draft.roles[.vision]?.connection = last.id
        precondition(draft.removeConnection(middle.id, replacingWith: first.id))
        draft.updateConnection(middle.id) { $0.sealedKey = nil }
        precondition(draft.connection(last.id) == last)
        precondition(draft.spec(.embedding).connection == first.id)
        precondition(draft.roles[.vision]?.connection == last.id)
        draft.updateConnection(last.id) { $0.name = "重命名" }
        precondition(draft.connection(last.id)?.name == "重命名")
        precondition(draft.removeConnection(first.id, replacingWith: last.id))
        precondition(draft.roles.values.allSatisfy { $0.connection == last.id })
        precondition(!draft.removeConnection(last.id, replacingWith: first.id))
        precondition(!draft.removeConnection(last.id, replacingWith: last.id))
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(draft))
        precondition(restored == draft && restored.connections.count == 1)
        print("PASS 100 add/remove cycles, late edits, middle and first removal, role reassignment and last-service guard")
    }
}
