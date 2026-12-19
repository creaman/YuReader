import Foundation

struct ModelPolicy {
    let timeout:TimeInterval
    let reserve:Int
    let options:[String:Any]

    init(model:String,base:URL) {
        let name=model.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        let host=base.host?.lowercased() ?? ""
        let bailian=host.hasSuffix(".aliyuncs.com")
        if bailian && name=="glm-5.3" {
            options=["reasoning_effort":"low"]
            reserve=8192
            timeout=240
        } else {
            options=bailian && name.hasPrefix("qwen") ? ["enable_thinking":false]:[:]
            reserve=0
            timeout=180
        }
    }
}
