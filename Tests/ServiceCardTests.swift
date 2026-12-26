import Foundation

// Only the default mode is needed to construct preferences without the retrieval engine.
enum EngineMode: String, Codable { case auto }

@main struct ServiceCardTests {
    static func main() throws {
        for address in ["http://example.org", "https://me:password@example.org", "https://example.org/?key=value", "https://example.org/#secret", "http://localhost.example.org"] {
            precondition((try? Connection(address:address).endpoint()) == nil)
        }
        for address in [ModelProvider.bailian.address,"http://127.0.0.1:8080/v1","http://localhost:9000"] {
            precondition((try? Connection(address:address).endpoint()) != nil)
        }
        print("PASS service address restrictions and loopback")
        for provider in ModelProvider.allCases {
            var empty = Preferences()
            precondition(empty.connections.isEmpty && empty.roles.isEmpty)
            precondition(Purpose.allCases.allSatisfy { empty.spec($0).model.isEmpty })
            empty.addService(provider)
            let id = empty.connections[0].id
            precondition(empty.spec(.reading).model == (provider.textModels.first ?? ""))
            precondition(empty.spec(.embedding).model == (provider.embeddings.first ?? ""))
            precondition(empty.roles[.vision]?.follows == true && empty.roles[.translating]?.follows == true)
            precondition(empty.removeConnection(id,replacingWith:nil))
            precondition(empty == Preferences())
        }
        print("PASS empty start, first service assignment and removal for every provider")
        precondition(Purpose.allCases.first == .reading && Purpose.reading.displayName == "解读与问答")
        precondition(Purpose.reading.rawValue == "论文解读")
        var draft = Preferences()
        draft.addService(.bailian)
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
        for type in ModelProvider.allCases {
            var copy=draft
            let id=copy.connections[0].id
            copy.changeProvider(id,to:type)
            let service=copy.connections[0]
            precondition(service.provider == type && service.address == type.address)
            precondition(copy.spec(.reading).model == (type.textModels.first ?? ""))
            precondition(copy.spec(.embedding).model == (type.embeddings.first ?? ""))
            copy.updateConnection(id) { $0.address = "https://gateway.example/v1" }
            let restored=try JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(copy))
            let policy=ModelPolicy(provider:restored.connections[0].provider,model:copy.spec(.reading).model)
            let limit = (type == .openAI || type == .bailian) ? "max_completion_tokens" : "max_tokens"
            let body=policy.body(["max_tokens":64,"temperature":0])
            precondition(body[limit] as? Int == 64+policy.reserve)
            precondition(body[limit == "max_tokens" ? "max_completion_tokens":"max_tokens"] == nil)
            precondition((body["temperature"] != nil) == (type == .custom))
        }
        let qwen = ModelPolicy(provider:.bailian,model:"qwen4-max",forStudy:true)
        precondition(qwen.requestTimeout(limit:5400)==240 && qwen.requestTimeout(limit:qwen.studyRetryLimit!)==480)
        precondition(ModelPolicy(provider:.bailian,model:"qwen4-max").requestTimeout(limit:30000)==240)
        precondition(qwen.outputLimit(5400)==9496 && qwen.outputLimit(qwen.studyRetryLimit!)==32768)
        precondition(ModelPolicy(provider:.bailian,model:"qwen4-max").studyRetryLimit==nil)
        precondition(ModelPolicy(provider:.custom,model:"qwen4-max",forStudy:true).studyRetryLimit==nil)
        let flash = ModelPolicy(provider:.deepSeek,model:"deepseek-flash",forStudy:true)
        for (requested,expected) in [(1500,4096),(5400,5400),(9496,9496),(13592,12000)] {
            let body = flash.body(["reasoning_effort":"high","max_completion_tokens":requested])
            precondition(body["max_tokens"] as? Int == expected && body["max_completion_tokens"] == nil)
            precondition(body["reasoning_effort"] == nil && body["thinking"] as? [String:String] == ["type":"disabled"])
        }
        for other in [ModelPolicy(provider:.deepSeek,model:"deepseek-flash"),
                      ModelPolicy(provider:.deepSeek,model:"deepseek-v4-pro",forStudy:true),
                      ModelPolicy(provider:.custom,model:"deepseek-flash",forStudy:true)] {
            let body = other.body([:],limit:1500)
            precondition(body["thinking"] == nil && body["max_tokens"] as? Int == 1500 + other.reserve)
        }
        print("PASS flash study budget and thinking isolation")
        for status in [400,401,403,404,429,500] {
            let error=ModelHTTPError.response(status,data:Data(#"{"error":{"message":"remote error: secret112"}} "#.utf8),key:"secret112")
            precondition(error.message=="HTTP \(status) · remote error: [REDACTED]")
        }
        print("PASS provider presets, custom hosts, model defaults, token policy and remote error redaction")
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
