import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ParsedPage: Codable {
    let text:String
    var ocr:[OCRLine]?
    var figures:[[Double]] = []
}

enum EngineMode:String,Codable,CaseIterable { case auto = "自动", on = "开启", off = "关闭" }
struct OCRLine:Codable { let text:String; let rect:[Double] }
struct Citation:Codable,Equatable {
    let page:Int
    let quote:String?
    let rect:[Double]?
    let start:Int
    let end:Int
}
struct Outline:Codable {
    struct Topic:Codable {
        let question:String
        let pages:[Int]
        var goal:String?
        var assets:[String]?
        var takeaway:String?
        var briefSection:Int?
        var followUp:String?
    }
    let title:String
    let overview:String
    let topics:[Topic]
    var thread:String?
    func valid(_ count:Int) -> Bool {
        !title.isEmpty && !overview.isEmpty && (1...14).contains(topics.count) &&
        Set(topics.map(\.question)).count == topics.count &&
        topics.allSatisfy { !$0.question.isEmpty && (1...8).contains($0.pages.count) &&
            $0.pages.allSatisfy { $0 > 0 && $0 <= count } }
    }
}

enum ReadingPolicy {
    static func tokens(_ text:String) -> Int {
        (text.unicodeScalars.reduce(0) { $0 + ($1.isASCII ? 1 : 5) } + 3)/4
    }
    static func damaged(_ text:String) -> Bool {
        let bad = text.unicodeScalars.filter { $0.value == 65533 || (0xE000...0xF8FF).contains($0.value) }.count
        return bad >= 5 && bad * 25 > text.unicodeScalars.count
    }
    static func recommend(pages:Int, weak:Int, complex:Int) -> Bool {
        weak >= max(1,min(4,(pages+4)/5)) || complex >= max(2,(pages+3)/4)
    }
    static func citationKey(_ text:String)->String {
        text.precomposedStringWithCompatibilityMapping.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    // A scan may lose punctuation, subscripts or single letters. Require two
    // distinctive, ordered pieces of the same quote within a small region.
    static func scanMatch(_ quote:String, lines:[String]) -> ClosedRange<Int>? {
        if let exact=match(quote,lines:lines) {return exact}
        let key=Array(citationKey(quote))
        guard key.count>=24, key.count<=500 else {return nil}
        let values=lines.map(citationKey), page=values.joined()
        var hits=[(Int,Int)]()
        for i in stride(from:0,through:key.count-10,by:2) {
            let token=String(key[i..<(i+10)])
            guard let range=page.range(of:token), !page[range.upperBound...].contains(token) else {continue}
            hits.append((i,page.distance(from:page.startIndex,to:range.lowerBound)))
        }
        guard let first=hits.first, let last=hits.last,
              last.0-first.0>=10, last.0-first.0+10>=key.count*2/3,
              abs(last.1-first.1-last.0+first.0)<=max(4,key.count/8),
              hits.allSatisfy({abs($0.1-first.1-$0.0+first.0)<=max(4,key.count/8)}) else {return nil}
        var offset=0, start:Int?
        for (index,line) in values.enumerated() {
            offset+=line.count
            if start==nil && offset>first.1 {start=index}
            if let start, offset>=last.1+10 {return index-start<=5 ? start...index:nil}
        }
        return nil
    }

    static func match(_ quote:String, lines:[String]) -> ClosedRange<Int>? {
        let key=citationKey(quote)
        guard key.count >= 5 else {return nil}
        let values=lines.map(citationKey)
        let page=values.joined()
        func locate(_ fragment:String, unique:Bool)->ClosedRange<Int>? {
            guard let range=page.range(of:fragment) else {return nil}
            if unique && page[range.upperBound...].contains(fragment) {return nil}
            let start=page.distance(from:page.startIndex,to:range.lowerBound)
            let end=start+fragment.count
            var offset=0,first:Int?
            for (i,value) in values.enumerated() {
                offset += value.count
                if first == nil && offset>start { first=i }
                if let first,offset>=end {return first...i}
            }
            return nil
        }
        if let full=locate(key,unique:false) {return full}
        // A split column or formula can interrupt a quote in PDFKit's reading order.
        // A partial match may highlight only the unique, contiguous text it recovered.
        let length=max(28,(key.count*3+3)/4)
        guard length<key.count else {return nil}
        return locate(String(key.prefix(length)),unique:true) ?? locate(String(key.suffix(length)),unique:true)
    }
}

extension Client {
    func embed(_ input:[String]) async throws -> [[Float]] {
        var request = URLRequest(url:base.appendingPathComponent("embeddings"),timeoutInterval:120)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject:["input":input,"model":model])
        let session = ModelTransport.session()
        defer { session.invalidateAndCancel() }
        let (data,response) = try await ModelScheduler.shared.request(base) { try await session.data(for:request) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, ((try? JSONSerialization.jsonObject(with:data)) as? [String:Any])?["error"] == nil else { throw ModelHTTPError.response(status,data:data,key:key) }
        struct Reply:Decodable {
            struct Entry:Decodable { let index:Int; let embedding:[Float] }
            let data:[Entry]
        }
        TokenMeter.current?.record(data)
        let rows = try JSONDecoder().decode(Reply.self,from:data).data.sorted { $0.index < $1.index }
        guard rows.map(\.index) == Array(input.indices) else { throw ReaderError("向量响应条数或顺序异常。") }
        return try rows.map { try Evidence.normalized($0.embedding) }
    }
}

enum Evidence {
    struct Chunk:Codable { let page:Int; let text:String }

    static func missingValues(in table:[[String]], evidence:String) -> [String] {
        let pattern = #"-?[0-9]+(?:\.[0-9]+)?%?"#
        func numbers(_ text:String) -> [String] {
            let clean = text.replacingOccurrences(of:#"(?<=\d),(?=\d{3}\b)"#,with:"",options:.regularExpression)
                .replacingOccurrences(of:"−",with:"-").replacingOccurrences(of:" %",with:"%")
            guard let regex = try? NSRegularExpression(pattern:pattern) else { return [] }
            return regex.matches(in:clean,range:NSRange(clean.startIndex...,in:clean)).compactMap {
                guard let range = Range($0.range,in:clean) else { return nil }
                return String(clean[range])
            }
        }
        let found = Set(numbers(evidence))
        let expected = numbers(table.dropFirst().flatMap { $0.dropFirst() }.joined(separator:" "))
        return Array(Set(expected).subtracting(found)).sorted()
    }
    static func normalized(_ v:[Float]) throws -> [Float] {
        let length = v.reduce(Float(0)) { $0 + $1*$1 }.squareRoot()
        guard length.isFinite, length > 0 else { throw ReaderError("收到无效向量。") }
        return v.map { $0/length }
    }
    static func split(_ pages:[ParsedPage]) -> [Chunk] {
        var items = [Chunk]()
        for (index,page) in pages.enumerated() {
            var text = page.text[...]
            while !text.isEmpty {
                items.append(Chunk(page:index,text:String(text.prefix(1200))))
                if text.count <= 1200 { break }
                text = text.dropFirst(1080)
            }
        }
        return items
    }
    static func build(_ chunks:[Chunk], client:Client, cache:URL, report:@MainActor (String)->Void) async throws -> [[Float]] {
        guard !chunks.isEmpty else { throw ReaderError("没有可检索文字，请尝试使用高级文档解析。") }
        var vectors = [[Float]]()
        for offset in stride(from:0,to:chunks.count,by:8) {
            try Task.checkCancellation()
            let batch = chunks[offset..<min(chunks.count,offset+8)].map(\.text)
            let path = cache.appendingPathComponent("batch-\(offset).json")
            var rows:[[Float]] = Library.load(path,fallback:[])
            if rows.count != batch.count {
                rows = try await client.embed(batch)
                try Library.save(rows,to:path)
            }
            vectors += rows
            await report("索引 \(vectors.count)/\(chunks.count)")
        }
        return vectors
    }
}

/// Request-local accounting also covers embedding batches and repair attempts.
final class TokenMeter: @unchecked Sendable {
    @TaskLocal static var current: TokenMeter?
    private let lock = NSLock()
    private var totals = [0,0,0,0]

    struct Stage: Codable {
        var seconds: Double = 0
        var usage = [0,0,0,0]
    }
    private var samples = [String:Stage]()
    var stages: [String:Stage] { lock.withLock { samples } }

    // Each operation owns a counter, so parallel requests cannot bill one another.
    static func measure<T>(_ label:String, _ work:() async throws -> T) async rethrows -> T {
        guard let parent=current else {return try await work()}
        let child=TokenMeter()
        let start=DispatchTime.now().uptimeNanoseconds
        defer {
            let elapsed=Double(DispatchTime.now().uptimeNanoseconds-start)/1e9
            parent.merge(label, elapsed, child.counts)
        }
        return try await $current.withValue(child) { try await work() }
    }

    private func merge(_ label:String,_ seconds:Double,_ usage:[Int]) {
        lock.withLock {
            var stage=samples[label] ?? Stage()
            stage.seconds+=seconds
            for i in usage.indices {
                stage.usage[i]+=usage[i]
                totals[i]+=usage[i]
            }
            samples[label]=stage
        }
    }
    var counts: [Int] { lock.withLock { totals } }
    func record(_ data:Data) {
        let root = try? JSONSerialization.jsonObject(with:data) as? [String:Any]
        record(root?["usage"] as? [String:Any])
    }
    func record(_ usage:[String:Any]?) {
        lock.withLock {
            totals[2] += 1
            guard let usage,let total=usage["total_tokens"] as? Int else { totals[3]+=1; return }
            let output = usage["completion_tokens"] as? Int ?? 0
            totals[0] += total-output
            totals[1] += output
        }
    }
}
