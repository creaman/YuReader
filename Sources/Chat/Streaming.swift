import Foundation

extension Client {
    func chatText(_ prompt:String,partial:(String) async -> Void) async throws ->String {
#if canImport(Darwin)
        let policy=self.policy
        var request=URLRequest(url:base.appendingPathComponent("chat/completions"),timeoutInterval:policy.timeout)
        request.httpMethod="POST"
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        var body:[String:Any]=["model":model,"messages":[["role":"user","content":prompt]],
                               "stream":true,"stream_options":["include_usage":true]]
        body = policy.body(body,limit:2600)
        request.httpBody=try JSONSerialization.data(withJSONObject:body)
        let session=ModelTransport.session()
        defer {session.invalidateAndCancel()}
        let (result,response)=try await ModelScheduler.shared.request(base) { () async throws -> (String,URLResponse) in
            let (bytes,response)=try await session.bytes(for:request)
            let status=(response as? HTTPURLResponse)?.statusCode ?? 0
            guard status==200 else {
                var errorData = Data()
                for try await byte in bytes.prefix(65536) {errorData.append(byte)}
                bytes.task.cancel()
                return (String(decoding:errorData,as:UTF8.self),response)
            }
            var result="",last=Date.distantPast,finished=false, pending=false
            var usage:[String:Any]?
            for try await line in bytes.lines {
                try Task.checkCancellation()
                let data=line.hasPrefix("data:") ? String(line.dropFirst(5)).trimmingCharacters(in:.whitespaces):line
                if data=="[DONE]" {finished=true;break}
                guard let obj=try? JSONSerialization.jsonObject(with:Data(data.utf8)) as? [String:Any] else {continue}
                if obj["error"] != nil { throw ModelHTTPError.response(status,data:Data(data.utf8),key:key) }
                if let counts=obj["usage"] as? [String:Any] {usage=counts}
                guard let choice=(obj["choices"] as? [[String:Any]])?.first else {continue}
                if let end=choice["finish_reason"] as? String {
                    guard end=="stop" else {throw ReaderError("回答未完成，请重试。")}
                    finished=true
                }
                let delta=(choice["delta"] ?? choice["message"]) as? [String:Any]
                guard let content=delta?["content"] as? String, !content.isEmpty else {continue}
                result += content
                pending = true
                if Date().timeIntervalSince(last)>0.09 {
                    await partial(result)
                    last=Date()
                    pending=false
                }
            }
            TokenMeter.current?.record(usage)
            guard finished,!result.isEmpty else {throw ReaderError("模型响应不完整，请重试。")}
            if pending { await partial(result) }
            return (result,response)
        }
        let status=(response as? HTTPURLResponse)?.statusCode ?? 0
        guard status==200 else {throw ModelHTTPError.response(status,data:Data(result.utf8),key:key)}
        return result
#else
        return try await send(prompt,limit:2600)
#endif
    }
}
