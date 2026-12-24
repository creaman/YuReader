import Foundation

struct ArxivPaper: Identifiable, Codable, Equatable {
    let id, title, abstract, category, published, updated: String
    let authors: [String]
    var doi: String?
    var journal: String?
    var submittedAt: String?
}

struct ArxivPage {
    let papers: [ArxivPaper]
    let total: Int
    let next: Int
}

enum SearchField: String, CaseIterable, Codable {
    case all = "全部", title = "标题", author = "作者", category = "分类"
}

enum ArxivOrder: String, CaseIterable {
    case relevance = "相关性", latest = "最新提交", updated = "最近修订"
    var key: String {
        switch self {
        case .relevance: return "relevance"
        case .latest: return "submittedDate"
        case .updated: return "lastUpdatedDate"
        }
    }
}

struct ArxivQuery: Hashable {
    let text: String
    var field: SearchField = .all
    var order: ArxivOrder = .relevance
    var start = 0
    var identifier: String? {
        let raw = text.components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? text
        return IdentifierKind.arxiv.value(raw)
    }
    func url() throws -> URL {
        var parts = URLComponents(string: "https://export.arxiv.org/api/query")!
        let value = text.replacingOccurrences(of: "\"", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !value.isEmpty, value.count <= 420 else { throw ReaderError("请输入 1 至 420 个字符。") }
        if let id = identifier {
            parts.queryItems = [URLQueryItem(name: "id_list", value: id)]
        } else {
            let expression: String
            switch field {
            case .title: expression = "ti:\"\(value)\""
            case .author: expression = "au:\"\(value)\""
            case .category: expression = "cat:\"\(value)\""
            case .all:
                expression = value.split(separator: " ").map { "all:\"\($0)\"" }.joined(separator: " AND ")
            }
            parts.queryItems = [
                URLQueryItem(name: "search_query", value: expression),
                URLQueryItem(name: "start", value: String(start)),
                URLQueryItem(name: "max_results", value: "20"),
                URLQueryItem(name: "sortBy", value: order.key),
                URLQueryItem(name: "sortOrder", value: "descending")
            ]
        }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw ReaderError("检索词无法编码。") }
        return url
    }
}

final class ArxivFeed: NSObject, XMLParserDelegate {
    private var entry = false
    private var fields = [String:String]()
    private var authors = [String]()
    private var buffer = ""
    private var papers = [ArxivPaper]()
    private var total: Int?
    private var count = 0
    private var issue: String?

    func decode(_ data: Data, start: Int) throws -> ArxivPage {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { throw ReaderError("arXiv 返回内容不完整，请重试。") }
        if let issue { throw ReaderError(issue) }
        guard let total, total >= 0, count == papers.count else {
            throw ReaderError("无法解析 arXiv 的检索结果。")
        }
        return ArxivPage(papers: papers, total: total, next: start + count)
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String:String]) {
        buffer = ""
        if element == "entry" {
            entry = true
            fields = [:]
            authors = []
        }
        if element == "arxiv:primary_category" { fields["category"] = attributes["term"] }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }
    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let value = buffer.replacingOccurrences(of:"\r\n", with:"\n")
            .components(separatedBy:"\n\n")
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator:" ") }
            .filter { !$0.isEmpty }.joined(separator:element == "summary" ? "\n\n":" ")
        buffer = ""
        if element == "opensearch:totalResults" { total = Int(value) }
        guard entry else { return }
        switch element {
        case "name": authors.append(value)
        case "id","title","summary","published","updated","arxiv:doi","arxiv:journal_ref": fields[element] = value
        case "entry":
            count += 1
            entry = false
            if fields["title"]?.lowercased() == "error" { issue = fields["summary"] ?? "arXiv 查询失败"; return }
            guard let id = IdentifierKind.arxiv.value(fields["id"] ?? ""),
                  let title = fields["title"], !title.isEmpty, let abstract = fields["summary"] else { return }
            papers.append(ArxivPaper(id: id, title: title, abstract: abstract, category: fields["category"] ?? "",
                                     published: String((fields["published"] ?? "").prefix(10)),
                                     updated: String((fields["updated"] ?? "").prefix(10)), authors: authors,
                                     doi: fields["arxiv:doi"], journal: fields["arxiv:journal_ref"], submittedAt: fields["published"]))
        default: break
        }
    }
}

actor ArxivService {
    static let shared = ArxivService()
    private var cache = [ArxivQuery:(Date, ArxivPage)]()
    private var busy = false
    private var earliest = ContinuousClock.now
    private let session = URLSession(configuration: .ephemeral)

    func search(_ query: ArxivQuery, refresh: Bool = false) async throws -> ArxivPage {
        let url = try query.url()
        while busy { try await Task.sleep(for: .milliseconds(120)) }
        try Task.checkCancellation()
        if !refresh, let (date, page) = cache[query], Date().timeIntervalSince(date) < 900 { return page }
        busy = true
        defer { busy = false }
        try await Task.sleep(until: earliest, clock: .continuous)
        try Task.checkCancellation()
        earliest = .now + .seconds(3.1)
        var request = URLRequest(url: url, timeoutInterval: 35)
        request.setValue("YuReader/1.1 (https://yureader.xueqiusoft.com)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 429 || status == 503 { earliest = .now + .seconds(30) }
            throw ReaderError("arXiv HTTP \(status) · 请稍后重试。")
        }
        let page = try ArxivFeed().decode(data, start: query.start)
        if cache.count >= 48, let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) { cache[oldest.key] = nil }
        cache[query] = (Date(), page)
        return page
    }
}
