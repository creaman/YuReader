import SwiftUI

struct ResearchTopic: Identifiable, Codable {
    var id = UUID()
    var name: String
    var field: SearchField
    var term: String
    var refreshed: Date?
    var papers = [ArxivPaper]()
    var nextPage: Int?
    var query: ArxivQuery { ArxivQuery(text:term,field:field,order:.latest) }
}

struct TopicArchive: Codable {
    static let filename = "Subscriptions.json"
    var topics = [ResearchTopic]()
    var seen = Set<String>()

    func latest(_ id: UUID?) -> [ArxivPaper] {
        var unique = [String:ArxivPaper]()
        for topic in topics where id == nil || id == topic.id {
            for paper in topic.papers {
                if let prior = unique[paper.baseID],
                   prior.id.compare(paper.id,options:.numeric) != .orderedAscending { continue }
                unique[paper.baseID] = paper
            }
        }
        return unique.values.sorted {
            let a = $0.submittedAt ?? $0.published, b = $1.submittedAt ?? $1.published
            return a == b ? $0.id > $1.id : a > b
        }
    }
}

@MainActor final class TopicShelf: ObservableObject {
    enum Scope: Hashable { case search, following, topic(UUID) }
    @Published private(set) var archive = TopicArchive()
    @Published var focus = 0
    @Published var scope = Scope.search
    @Published var selected: String?
    @Published var editor: ResearchTopic?
    @Published private(set) var appending = false
    @Published var progress = ""
    @Published var message = ""
    @Published var pageError = ""
    @Published var sortByUpdate = false
    @Published var unreadOnly = false
    private var task: Task<Void,Never>?
    private let file = Library.papers.appendingPathComponent(TopicArchive.filename)
    private(set) var blocked = false
    var current: ResearchTopic? {
        guard case let .topic(id) = scope else { return nil }
        return archive.topics.first { $0.id == id }
    }
    var papers: [ArxivPaper] {
        let items = archive.latest(current?.id)
        guard sortByUpdate else { return items }
        return items.sorted { $0.updated > $1.updated }
    }
    var visible: [ArxivPaper] { papers.filter { !unreadOnly || !seen($0) || $0.id == selected } }
    var paper: ArxivPaper? { papers.first { $0.id == selected } }
    var busy: Bool { !progress.isEmpty }
    func seen(_ paper: ArxivPaper) -> Bool { archive.seen.contains(paper.baseID) }
    func count(_ id: UUID? = nil) -> Int { archive.latest(id).filter { !seen($0) }.count }

    init() {
        do {
            let previous = Library.root.appendingPathComponent(TopicArchive.filename)
            let fm = FileManager.default
            if !fm.fileExists(atPath:file.path), fm.fileExists(atPath:previous.path) {
                try fm.createDirectory(at:Library.papers,withIntermediateDirectories:true)
                try fm.moveItem(at:previous,to:file)
            }
            archive = try JSONDecoder().decode(TopicArchive.self,from:Data(contentsOf:file))
        }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile {}
        catch { blocked = true; message = "无法读取关注数据，已保留原文件。" }
    }

    @discardableResult private func store(_ value: TopicArchive) -> Bool {
        guard !blocked else { return false }
        do {
            var next = value
            next.seen.formIntersection(next.topics.flatMap { $0.papers.map(\.baseID) })
            try Library.save(next,to:file)
            archive = next
            return true
        } catch { message = error.localizedDescription; return false }
    }

    func choose(_ next: Scope) {
        guard next != scope else { return }
        selected = nil
        unreadOnly = false
        pageError = ""
        scope = next
    }

    func mark(_ items: [ArxivPaper], read: Bool = true) {
        var next = archive
        if read { next.seen.formUnion(items.map(\.baseID)) }
        else { next.seen.subtract(items.map(\.baseID)) }
        if next.seen != archive.seen { store(next) }
    }

    func validate(_ topic: ResearchTopic) -> String? {
        let name = topic.name.trimmingCharacters(in:.whitespacesAndNewlines)
        let term = topic.term.split(whereSeparator:\.isWhitespace).joined(separator:" ")
        if name.isEmpty || name.count > 32 { return "名称请填写 1 至 32 个字符。" }
        if term.isEmpty || term.count > 200 || topic.query.identifier != nil || term.contains("\"") {
            return "请填写有效的主题检索词，不能关注单篇论文。"
        }
        if term.range(of:#"\p{Han}"#,options:.regularExpression) != nil { return "中文请先在搜索中转换为英文，再关注此搜索。" }
        if topic.field == .category && term.range(of:#"^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+)?$"#,options:.regularExpression) == nil {
            return "每个主题填写一个 arXiv 分类，如 cs.CL。"
        }
        if archive.topics.contains(where: { other in
            other.id != topic.id && (other.name.lowercased() == name.lowercased() ||
                (other.field == topic.field && other.term.lowercased() == term.lowercased()))
        }) { return "已存在同名主题或相同检索条件。" }
        return nil
    }

    @discardableResult func save(_ draft: ResearchTopic) -> Bool {
        guard !busy, validate(draft) == nil else { return false }
        var next = archive, topic = draft
        topic.name = topic.name.trimmingCharacters(in:.whitespacesAndNewlines)
        topic.term = topic.term.split(whereSeparator:\.isWhitespace).joined(separator:" ")
        let index = next.topics.firstIndex { $0.id == topic.id }
        let changed = index.map { next.topics[$0].query != topic.query } ?? true
        if changed { topic.papers = []; topic.nextPage = nil; topic.refreshed = nil }
        if let index { next.topics[index] = topic } else { next.topics.append(topic) }
        guard store(next) else { editor = nil; return false }
        editor = nil
        choose(.topic(topic.id))
        if changed { selected = nil; refresh() }
        return true
    }

    func remove(_ id: UUID) {
        guard !busy else { return }
        var next = archive
        next.topics.removeAll { $0.id == id }
        if store(next) {
            editor = nil
            if scope == .topic(id) { choose(.following) }
            if selected != nil && paper == nil { selected = nil }
            message = ""
        }
    }

    func cancel() { task?.cancel(); task = nil; progress = ""; appending = false }

    var canLoadMore: Bool {
        if let current { return current.nextPage != nil }
        return archive.topics.contains { $0.nextPage != nil }
    }

    func refresh(topic: ResearchTopic? = nil, more:Bool = false) {
        let targets = ((topic ?? current).map { [$0] } ?? archive.topics).filter { !more || $0.nextPage != nil }
        guard !busy, !blocked, !targets.isEmpty else { return }
        message = ""
        pageError = ""
        let origin = scope
        appending = more
        progress = "正在刷新"
        task = Task {
            defer { if !Task.isCancelled { progress = ""; appending = false; task = nil } }
            var failures = [String]()
            for (offset,topic) in targets.enumerated() {
                guard !Task.isCancelled else { return }
                progress = "\(offset+1)/\(targets.count) · \(topic.name)"
                do {
                    var query = topic.query
                    if more { query.start = topic.nextPage ?? 0 }
                    let page = try await ArxivService.shared.search(query,refresh:!more)
                    try Task.checkCancellation()
                    var next = archive
                    guard let i = next.topics.firstIndex(where:{ $0.id == topic.id }) else { continue }
                    var ids = Set<String>()
                    let existing = next.topics[i].papers
                    let combined = more ? existing + page.papers : page.papers
                    next.topics[i].papers = combined.filter { ids.insert($0.id).inserted }
                    next.topics[i].nextPage = page.next < page.total && page.next > query.start && !page.papers.isEmpty ? page.next : nil
                    next.topics[i].refreshed = Date()
                    guard store(next) else { return }
                    if selected != nil && paper == nil { selected = nil }
                } catch {
                    if Task.isCancelled { return }
                    failures.append(topic.name+" · "+error.localizedDescription)
                }
            }
            if !failures.isEmpty {
                let detail = failures.joined(separator:"\n") + "（保留上次结果）"
                if more {
                    if scope == origin { pageError = detail }
                } else { message = detail }
            }
        }
    }
}
