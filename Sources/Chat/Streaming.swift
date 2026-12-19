import Foundation

extension Client {
    func chatText(_ prompt:String,partial:(String) async -> Void) async throws ->String {
#if canImport(Darwin)
        let policy=ModelPolicy(model:model,base:base)
        var request=URLRequest(url:base.appendingPathComponent("chat/completions"),timeoutInterval:policy.timeout)
        request.httpMethod="POST"
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        var body:[String:Any]=["model":model,"messages":[["role":"user","content":prompt]],
                               "stream":true,"stream_options":["include_usage":true],"max_tokens":2600+policy.reserve]
        for (key,value) in policy.options {body[key]=value}
        request.httpBody=try JSONSerialization.data(withJSONObject:body)
        let session=ModelTransport.session()
        defer {session.invalidateAndCancel()}
        let (result,response)=try await ModelScheduler.shared.request(base) { () async throws -> (String,URLResponse) in
            let (bytes,response)=try await session.bytes(for:request)
            let status=(response as? HTTPURLResponse)?.statusCode ?? 0
            guard status==200 else {bytes.task.cancel();return ("",response)}
            var result="",last=Date.distantPast,finished=false
            var usage:[String:Any]?
            for try await line in bytes.lines {
                try Task.checkCancellation()
                let data=line.hasPrefix("data:") ? String(line.dropFirst(5)).trimmingCharacters(in:.whitespaces):line
                if data=="[DONE]" {finished=true;break}
                guard let obj=try? JSONSerialization.jsonObject(with:Data(data.utf8)) as? [String:Any] else {continue}
                if let counts=obj["usage"] as? [String:Any] {usage=counts}
                guard let choice=(obj["choices"] as? [[String:Any]])?.first else {continue}
                if let end=choice["finish_reason"] as? String {
                    guard end=="stop" else {throw ReaderError("回答未完成，请重试。")}
                    finished=true
                }
                let delta=(choice["delta"] ?? choice["message"]) as? [String:Any]
                result+=delta?["content"] as? String ?? ""
                if Date().timeIntervalSince(last)>0.09 {await partial(result);last=Date()}
            }
            TokenMeter.current?.record(usage)
            guard finished,!result.isEmpty else {throw ReaderError("模型响应不完整，请重试。")}
            return (result,response)
        }
        let status=(response as? HTTPURLResponse)?.statusCode ?? 0
        if [400,422].contains(status) {return try await send(prompt,limit:2600)}
        guard status==200 else {throw ReaderError("问答服务 · HTTP \(status)")}
        return result
#else
        return try await send(prompt,limit:2600)
#endif
    }
}
