import Foundation
import CryptoKit

extension Preferences {
    @MainActor func resolve(_ role: Purpose, edits: [UUID:String] = [:]) throws -> Client {
        let item = spec(role)
        guard let service = connections.first(where: { $0.id == item.connection }),
              !item.model.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ReaderError("请为「\(role.rawValue)」选择服务并填写模型名。")
        }
        let address = try service.endpoint()
        let key = try Vault.key(service, edits: edits)
        return Client(base: address, model: item.model.trimmingCharacters(in:.whitespacesAndNewlines), key: key, provider:service.provider)
    }
}

@MainActor enum Vault {
    private static let keyFile = Library.settings.appendingPathComponent("device.key")

    private static func deviceKey(create:Bool) throws -> SymmetricKey {
        let fm = FileManager.default
        if !fm.fileExists(atPath:keyFile.path) && create {
            try fm.createDirectory(at:keyFile.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let bytes = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
            try bytes.write(to:keyFile,options:.withoutOverwriting)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:keyFile.path)
        }
        let data = try Data(contentsOf:keyFile)
        guard data.count == 32 else { throw ReaderError("本机加密文件异常。") }
        return SymmetricKey(data:data)
    }
    static func binding(_ service:Connection) -> Data {
        Data((service.id.uuidString + "|" + service.provider.rawValue + "|" + service.address).utf8)
    }
    static func key(_ service:Connection, edits:[UUID:String]) throws -> String {
        if let value = edits[service.id], !value.isEmpty { return value }
        if let bytes = service.sealedKey {
            do {
                let data = try AES.GCM.open(AES.GCM.SealedBox(combined:bytes),using:deviceKey(create:false),authenticating:binding(service))
                if let result = String(data:data,encoding:.utf8), !result.isEmpty { return result }
            } catch {
                throw ReaderError("无法解密「\(service.name)」，请在设置中重新填写 API Key。")
            }
        }
        throw ReaderError("请在全局设置中填写「\(service.name)」的 API Key 并保存。")
    }

    static func persist(_ prefs:Preferences, edits:[UUID:String], to file:URL) throws -> Preferences {
        var result = prefs
        for i in result.connections.indices {
            let service = result.connections[i]
            guard let value = edits[service.id], !value.isEmpty else { continue }
            let box = try AES.GCM.seal(Data(value.utf8),using:deviceKey(create:true),authenticating:binding(service))
            guard let encrypted = box.combined else { throw ReaderError("无法加密 API Key。") }
            result.connections[i].sealedKey = encrypted
        }
        try Library.save(result,to:file)
        return result
    }
}

struct Client {
    let base: URL
    let model: String
    let key: String
    var provider: ModelProvider = .custom
    var forStudy = false
    var policy:ModelPolicy { ModelPolicy(provider:provider,model:model,forStudy:forStudy) }

    func send(_ text: String, image: Data? = nil, limit: Int = 3000, json: Bool = false, timeout:TimeInterval? = nil) async throws -> String {
        var content: [[String:Any]] = [["type":"text", "text":text]]
        if let image {
            content.append(["type":"image_url","image_url":["url":"data:image/jpeg;base64," + image.base64EncodedString()]])
        }
        let policy=self.policy
        let budget=policy.outputLimit(limit)
        let interval = timeout ?? policy.requestTimeout(limit:limit)
        var request = URLRequest(url: base.appendingPathComponent("chat/completions"), timeoutInterval: interval)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String:Any] = ["model":model, "messages":[["role":"user","content":image == nil ? text as Any : content as Any]]]
        if json { body["response_format"] = ["type":"json_object"] }
        body = policy.body(body,limit:limit)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=interval
        config.timeoutIntervalForResource=timeout ?? policy.timeout*2
        let session=ModelTransport.session(config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await ModelScheduler.shared.request(base) { try await session.data(for:request) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let result = try? JSONSerialization.jsonObject(with: data) as? [String:Any]
        TokenMeter.current?.record(result?["usage"] as? [String:Any])
        guard status == 200, result?["error"] == nil else { throw ModelHTTPError.response(status,data:data,key:key) }
        if (result?["choices"] as? [[String:Any]])?.first?["finish_reason"] as? String == "length" { throw OutputTruncated(limit:budget,used:(result?["usage"] as? [String:Any])?["completion_tokens"] as? Int) }
        guard let choice = (result?["choices"] as? [[String:Any]])?.first,
              let message = choice["message"] as? [String:Any],
              let answer = message["content"] as? String, !answer.isEmpty else { throw ReaderError("模型没有返回文本。") }
        return answer
    }
}

extension Client {
    func availableModels() async throws -> [String] {
        var request = URLRequest(url:base.appendingPathComponent("models"),timeoutInterval:15)
        request.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
        let session = ModelTransport.session()
        defer { session.invalidateAndCancel() }
        let (data,response) = try await ModelScheduler.shared.request(base) { try await session.data(for:request) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = try? JSONSerialization.jsonObject(with:data) as? [String:Any]
        guard status == 200,object?["error"] == nil else { throw ModelHTTPError.response(status,data:data,key:key) }
        let ids = (object?["data"] as? [[String:Any]])?.compactMap{$0["id"] as? String} ?? []
        guard !ids.isEmpty else {throw ReaderError("未返回模型列表，可直接填写模型 ID。")}
        return Array(Set(ids)).sorted()
    }
}
