import SwiftUI
import PDFKit

extension ArxivPaper {
    var baseID: String {
        id.lowercased().replacingOccurrences(of: #"v\d+$"#, with: "", options: .regularExpression)
    }

    func checkIdentity(of record: PaperMetadata) throws {
        if let existing = record.downloadedID ?? record.arxiv?.text,
           existing.range(of: #"v[0-9]+$"#, options: [.regularExpression, .caseInsensitive]) != nil,
           existing.lowercased() != id.lowercased() {
            throw ReaderError("下载文件与库中已有版本完全相同，已保留原有版本信息。")
        }
    }

    func merge(into record: inout PaperMetadata) {
        func assign(_ key: WritableKeyPath<PaperMetadata,PaperMetadata.Value?>, _ text: String?) {
            guard let text, !text.isEmpty, record[keyPath:key]?.source != .manual else { return }
            record[keyPath:key] = .init(text: text, source: .arxiv)
        }
        record.downloadedID = id
        assign(\.arxiv, id)
        assign(\.title, title)
        assign(\.authors, authors.joined(separator: ", "))
        assign(\.abstract, abstract)
        if record.year == nil, published.count >= 4 { assign(\.year, String(published.prefix(4))) }
        if let doi { assign(\.doi, IdentifierKind.doi.value(doi)) }
        if record.venue == nil { assign(\.venue, journal) }
    }
}

struct DiscoveryMatch {
    let paper: Paper
    let exact: Bool
    let reason: String
}

extension Reader {
    func match(_ result: ArxivPaper) -> DiscoveryMatch? {
        let id = result.id.lowercased()
        let title = PaperSummary.fold(result.title)
        var candidate: DiscoveryMatch?
        for paper in papers {
            guard let summary = summaries[paper.id] else { continue }
            if let local = summary.arxivID?.lowercased() {
                if local == id {
                    return DiscoveryMatch(paper: paper, exact: true, reason: "已在论文库")
                }
                if local.replacingOccurrences(of: #"v\d+$"#, with: "", options: .regularExpression) == result.baseID {
                    candidate = DiscoveryMatch(paper: paper, exact: false, reason: "库中已有 \(local)")
                    continue
                }
            }
            if candidate == nil {
                if let doi = result.doi, !doi.isEmpty, summary.doiID?.lowercased() == doi.lowercased() {
                    candidate = DiscoveryMatch(paper: paper, exact: false, reason: "库中已有相同 DOI")
                } else if PaperSummary.fold(paper.title) == title {
                    candidate = DiscoveryMatch(paper: paper, exact: false, reason: "库中已有同名论文")
                }
            }
        }
        return candidate
    }
}

enum DiscoveryPDF {
    static func validate(_ file: URL, for paper: ArxivPaper) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard data.starts(with: Data("%PDF-".utf8)),
              data.suffix(4096).range(of: Data("%%EOF".utf8)) != nil,
              let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0,
              let first = pdf.page(at: 0) else {
            throw ReaderError("下载内容不是完整、可阅读的 PDF。请重新下载。")
        }
        if let line = first.string?.split(separator: "\n").first(where: { $0.lowercased().hasPrefix("arxiv:") }),
           let token = line.dropFirst(6).split(whereSeparator: \.isWhitespace).first,
           let printed = IdentifierKind.arxiv.value(String(token))?.lowercased(),
           printed != paper.baseID && printed != paper.id.lowercased() {
            throw ReaderError("PDF 标注的 arXiv 编号或版本与检索结果不符，已停止入库。")
        }
    }

    static func fetch(_ paper: ArxivPaper) async throws -> URL {
        guard IdentifierKind.arxiv.value(paper.id) == paper.id,
              let url = URL(string: "https://arxiv.org/pdf/" + paper.id) else {
            throw ReaderError("arXiv 编号无效。")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 300
        let session = ModelTransport.session(config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.setValue("YuReader/1.2 (https://yureader.xueqiusoft.com)", forHTTPHeaderField: "User-Agent")
        let (tmp, response) = try await session.download(for: request)
        do {
            try Task.checkCancellation()
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw ReaderError("arXiv PDF · HTTP \(code)") }
            try validate(tmp, for: paper)
            return tmp
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}

@MainActor final class PaperTransfer: ObservableObject {
    @Published private(set) var active: ArxivPaper?
    @Published private(set) var saving = false
    @Published private(set) var failure: (String, String)?
    private var task: Task<Void,Never>?

    func cancel() {
        if !saving { task?.cancel() }
    }

    func start(_ paper: ArxivPaper, group: String, reader: Reader, confirmed: String? = nil, saveForLater: Bool = false) {
        guard active == nil, !reader.transferring, reader.canEditLibrary() else { return }
        failure = nil
        let match = reader.match(paper)
        if match?.exact == true {
            if group != "all" || saveForLater, let existing = match?.paper { reader.include(existing.id, in: group,saveForLater:saveForLater) }
            return
        }
        guard match == nil || match?.paper.id == confirmed else { return }
        active = paper
        task = Task {
            defer { saving = false; active = nil; task = nil }
            do {
                let resolved:ArxivPaper
                if paper.id == paper.baseID {
                    let page = try await ArxivService.shared.search(ArxivQuery(text:paper.id))
                    guard let version = page.papers.first(where:{ $0.baseID == paper.baseID && $0.id != $0.baseID }) else {
                        throw ReaderError("暂时无法核实 arXiv 版本，请稍后重试。")
                    }
                    resolved = version
                } else { resolved = paper }
                try Task.checkCancellation()
                if let existing = reader.match(resolved), existing.exact {
                    if group != "all" || saveForLater { reader.include(existing.paper.id,in:group,saveForLater:saveForLater) }
                    return
                }
                let file = try await DiscoveryPDF.fetch(resolved)
                defer { try? FileManager.default.removeItem(at: file) }
                try Task.checkCancellation()
                saving = true
                try await reader.importDiscovery(file, paper: resolved, group: group, confirmed: confirmed, saveForLater: saveForLater)
            } catch {
                if !Task.isCancelled { failure = (paper.id, error.localizedDescription) }
            }
        }
    }
}
