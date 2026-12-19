import Foundation

enum Journal {
    static let file = Library.logs.appendingPathComponent("diagnostics.log")
    private static let queue = DispatchQueue(label: "com.xueqiusoft.yureader.log")
    static func sanitized(_ event:String) -> String {
        String(event.prefix(2048))
            .replacingOccurrences(of:#"(?i)https?://[^\s]+"#,with:"[地址]",options:.regularExpression)
            .replacingOccurrences(of:#"(?i)\b(bearer\s+|sk-|(?:api[_-]?key|access_token|token)["']?\s*[:=]\s*["']?)[^\s,;"']+"#,with:"[凭证]",options:.regularExpression)
            .replacingOccurrences(of:#"[\r\n\t]+"#,with:" ",options:.regularExpression)
    }
    static func write(_ event: String) {
        queue.async {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at:Library.logs,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                if !fm.fileExists(atPath:file.path) {
                    guard fm.createFile(atPath:file.path,contents:nil,attributes:[.posixPermissions:0o600]) else {return}
                }
                let info = try fm.attributesOfItem(atPath:file.path)
                guard info[.type] as? FileAttributeType == .typeRegular else {return}
                if info[.posixPermissions] as? Int != 0o600 {
                    try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
                }
            } catch {return}
            guard let handle = try? FileHandle(forWritingTo:file) else { return }
            defer { try? handle.close() }
            if (try? handle.seekToEnd()) ?? 0 > 2_000_000 { try? handle.truncate(atOffset:0) }
            try? handle.write(contentsOf:Data("\(Date().ISO8601Format())  \(sanitized(event))\n".utf8))
        }
    }
}

enum NoteParser {
    typealias Row = [String:Any]

    static func string(_ value:Any?) -> String? {
        guard let text = value as? String else { return nil }
        let clean = text.trimmingCharacters(in:.whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }
    static func number(_ v:Any?) -> Double? {
        (v as? NSNumber)?.doubleValue ?? string(v).flatMap(Double.init)
    }
    static func box(_ raw:Any?) -> [Double]? {
        var data = raw
        if let s = string(raw) { data = try? JSONSerialization.jsonObject(with:Data(s.utf8)) }
        if let obj = data as? Row {
            data = obj["bbox"] ?? obj["box"] ?? ["left","top","right","bottom"].compactMap { obj[$0] }
        }
        guard let items = data as? [Any], items.count == 4 else { return nil }
        let coords = items.compactMap(number)
        guard coords.count == 4, coords.allSatisfy({ (0...1).contains($0) }),
              coords[2]-coords[0] > 0.025, coords[3]-coords[1] > 0.025 else { return nil }
        return coords
    }
}
