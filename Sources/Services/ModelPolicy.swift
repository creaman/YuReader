import Foundation

enum ModelProvider:String, Codable, CaseIterable {
    case bailian, openAI, deepSeek, custom

    var title:String {
        switch self {
        case .bailian: return "阿里云百炼"
        case .openAI: return "OpenAI"
        case .deepSeek: return "DeepSeek"
        case .custom: return "自定义（OpenAI 兼容）"
        }
    }
    var address:String {
        switch self {
        case .bailian: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .openAI: return "https://api.openai.com/v1"
        case .deepSeek: return "https://api.deepseek.com"
        case .custom: return ""
        }
    }
    var textModels:[String] {
        switch self {
        case .bailian: return ["qwen4-max","glm-5.3"]
        case .openAI: return ["gpt-6.3-astra"]
        case .deepSeek: return ["deepseek-flash","deepseek-v4-pro"]
        case .custom: return []
        }
    }
    var embeddings:[String] {
        switch self {
        case .bailian: return ["qwen3.7-text-embedding"]
        case .openAI: return ["text-embedding-3-large","text-embedding-3-small"]
        case .deepSeek,.custom: return []
        }
    }
}

struct ModelPolicy {
    let provider: ModelProvider
    let model:String
    var forStudy = false
    private var directStudy: Bool { forStudy && provider == .deepSeek && name == "deepseek-flash" }
    var timeout:TimeInterval { directStudy || reserve > 0 ? 240 : 180 }
    // A truncated structured reply can need the full reasoning and output budget.
    func requestTimeout(limit:Int) -> TimeInterval {
        if let retry = studyRetryLimit, limit >= retry { return timeout * 2 }
        return timeout
    }
    func outputLimit(_ requested:Int) -> Int {
        directStudy ? min(12000, max(4096, requested)) : requested + reserve
    }
    // Reasoning and structured responses share the provider's limit.
    var studyRetryLimit:Int? {
        guard forStudy, provider == .bailian, name == "qwen4-max" else {return nil}
        return 32768 - reserve
    }
    var reserve:Int {
        switch provider {
        case .openAI where name.hasPrefix("gpt-6"): return 2048
        case .bailian where name == "glm-5.3": return 8192
        case .bailian where name.hasPrefix("qwen4-"): return 4096
        case .deepSeek: return directStudy ? 0 : 4096
        default: return 0
        }
    }
    private var name:String { model.lowercased() }
    var tokenLimitKey:String {
        if provider == .openAI || (provider == .bailian && name.hasPrefix("qwen4-")) {
            return "max_completion_tokens"
        }
        return "max_tokens"
    }

    // The selected protocol is independent of the endpoint, including private gateways.
    func body(_ input:[String:Any], limit:Int? = nil) -> [String:Any] {
        var result = input
        result["model"] = model
        let modern = result.removeValue(forKey:"max_completion_tokens") as? Int
        let legacy = result.removeValue(forKey:"max_tokens") as? Int
        if let budget = limit ?? modern ?? legacy {
            result[tokenLimitKey] = outputLimit(budget)
        }
        if provider != .custom {
            for key in ["temperature","top_p","reasoning_effort","thinking","enable_thinking"] {
                result.removeValue(forKey:key)
            }
        }
        // Structured reading needs the output allowance for the article and its evidence.
        if directStudy { result["thinking"] = ["type":"disabled"] }
        return result
    }
}

struct ModelHTTPError: LocalizedError {
    let status:Int
    let message:String
    var errorDescription:String? { message }
}

extension ModelHTTPError {
    static func response(_ status:Int, data:Data, key:String) -> Self {
        let object = try? JSONSerialization.jsonObject(with:data) as? [String:Any]
        let error = object?["error"] as? [String:Any] ?? object
        let detail = error?["message"] as? String ?? object?["error"] as? String
            ?? error?["detail"] as? String ?? String(decoding:data,as:UTF8.self)
        var original = detail.trimmingCharacters(in:.whitespacesAndNewlines)
        if !key.isEmpty { original = original.replacingOccurrences(of:key,with:"[REDACTED]") }
        original = original.replacingOccurrences(of:#"(?i)\b(?:Bearer\s+|sk-)[^\s"']+"#,with:"[REDACTED]",options:.regularExpression)
        let prefix = status == 200 ? "" : "HTTP \(status)"
        return Self(status:status,message:[prefix, String(original.prefix(4096))].filter{!$0.isEmpty}.joined(separator:" · "))
    }
}
