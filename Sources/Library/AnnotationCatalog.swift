import SwiftUI

struct LibraryMark: Identifiable {
    struct Key: Hashable {
        let paper: String
        let translated: Bool
        let uuid: UUID
    }
    let id: Key
    let row: AnnotationRow
    let archived: Bool
    let modified: Date
    let searchable: String
}

struct MarkFilter: Equatable {
    var translated: Bool?
    var color: HighlightColor?
    var notesOnly = false
}

// The per-document files remain the source of truth. Keep only an in-memory projection.
@MainActor final class AnnotationCatalog: ObservableObject {
    typealias Key = LibraryMark.Key
    private var papers = [String:[LibraryMark]]()
    private var titles = [String:String]()
    private var ordered = [LibraryMark]()
    private var active = false
    @Published private(set) var results = [LibraryMark]()
    @Published var selected: Key?
    @Published var query = "" { didSet { search() } }
    @Published var filter = MarkFilter() { didSet { search() } }
    @Published var showing = false
    var count: Int { papers.values.reduce(0) { $0 + $1.count } }

    func display(_ enabled: Bool) {
        active = enabled
        if enabled { rebuild() }
        else { ordered = []; results = []; showing = false }
    }

    func remove(_ id: String) {
        titles[id] = nil
        papers[id] = nil
        if selected?.paper == id { selected = nil }
        rebuild()
    }

    func rename(_ paper: Paper) {
        titles[paper.id] = PaperSummary.fold(paper.title)
        search()
    }

    func read(_ paper: Paper) {
        let versions = (try? AnnotationStore.versions(in: paper.directory, excluding: nil)) ?? []
        let current = versions.isEmpty ? nil : try? AnnotationStore.location(paper, translated:true).lastPathComponent
        let original = paper.directory.appendingPathComponent("Highlights.json")
        var rows = [LibraryMark]()
        var seen = Set<Key>()
        for url in [original] + versions.sorted(by: { $0.lastPathComponent == current && $1.lastPathComponent != current }) {
            guard let entries = try? AnnotationStore.historicalRows(url) else { continue }
            let date = (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            for entry in entries.reversed() {
                let key = Key(paper:paper.id, translated:url != original, uuid:entry.id)
                guard seen.insert(key).inserted else { continue }
                rows.append(Self.mark(key, entry, archived:key.translated && url.lastPathComponent != current, fallback:date))
            }
        }
        papers[paper.id] = rows
        titles[paper.id] = PaperSummary.fold(paper.title)
        rebuild()
    }

    private static func mark(_ key: Key, _ entry: TextHighlight, archived: Bool, fallback: Date) -> LibraryMark {
        LibraryMark(id:key, row:AnnotationRow(entry:entry, translated:key.translated),
                    archived:archived, modified:entry.modified ?? fallback,
                    searchable:PaperSummary.fold(entry.text + "\n" + (entry.note ?? "")))
    }

    func update(_ paper: Paper, translated: Bool, id: UUID, entry: TextHighlight?) {
        let key = Key(paper:paper.id, translated:translated, uuid:id)
        if translated && entry == nil {
            // A previous revision may still contain this annotation.
            read(paper)
        } else {
            papers[paper.id]?.removeAll { $0.id == key }
            if let entry {
                papers[paper.id,default:[]].insert(Self.mark(key,entry,archived:false,fallback:Date()), at:0)
                titles[paper.id] = PaperSummary.fold(paper.title)
            }
            rebuild()
        }
        if entry == nil && selected == key { selected = nil }
    }

    func entries(for id: String) -> [LibraryMark] { (papers[id] ?? []).sorted { $0.modified > $1.modified } }

    func hasMarks(_ id: String) -> Bool { papers[id]?.isEmpty == false }

    private func rebuild() {
        guard active else { return }
        ordered = papers.keys.sorted().flatMap { papers[$0] ?? [] }.sorted { $0.modified > $1.modified }
        search()
    }

    private func search() {
        guard active else { return }
        let terms = PaperSummary.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        let remaining = terms.isEmpty ? [:] : titles.mapValues { title in
            terms.filter { !title.contains($0) }
        }
        let f = filter
        results = ordered.filter { mark in
            (f.translated == nil || f.translated == mark.id.translated) &&
            (f.color == nil || f.color == mark.row.entry.color) &&
            (!f.notesOnly || mark.row.entry.note?.isEmpty == false) &&
            (remaining[mark.id.paper] ?? terms).allSatisfy { mark.searchable.contains($0) }
        }
    }
}

extension Reader {
    func refreshMarks(_ item: Paper) {
        marks.read(item)
        contentFlags[item.id] = ContentFlag.read(item, annotated:marks.hasMarks(item.id))
    }

    @discardableResult
    func openMark(_ mark: LibraryMark) -> AnnotationRow? {
        guard flushAnnotations() else { return nil }
        sourceView.highlights.closeEditor()
        second.highlights.closeEditor()
        let samePaper = current == mark.id.paper
        select(mark.id.paper, preserveScope:true)
        guard let paper, current == mark.id.paper else { return nil }
        if mark.id.translated && available { loadTranslationForMarks(paper) }
        let controller = (mark.id.translated ? second : sourceView).highlights
        guard let live = controller.records.first(where:{ $0.id == mark.id.uuid }) else {
            refreshMarks(paper)
            showNotice(mark.id.translated ? "请在「批注」中的「旧译文」查看原摘录" : "未找到这条批注，已刷新列表")
            return nil
        }
        let row = AnnotationRow(entry:live, translated:mark.id.translated)
        marks.selected = mark.id
        locateAnnotation(row, record:samePaper)
        return row
    }
}
