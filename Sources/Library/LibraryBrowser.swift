import SwiftUI

enum LibraryOrder:String,CaseIterable {
    case imported="导入时间", recent="最近阅读", year="发表年份", title="论文标题"
}

struct LibraryBrowser {
    private static let historyKey="library.recent"
    private static let orderKey="library.order"
    private static let ascendingKey="library.ascending"
    var order=LibraryOrder(rawValue:UserDefaults.standard.string(forKey:orderKey) ?? "") ?? .imported {
        didSet { UserDefaults.standard.set(order.rawValue,forKey:Self.orderKey) }
    }
    var ascending=UserDefaults.standard.bool(forKey:ascendingKey) {
        didSet { UserDefaults.standard.set(ascending,forKey:Self.ascendingKey) }
    }
    private(set) var recent=[String]() {
        didSet {UserDefaults.standard.set(recent,forKey:Self.historyKey)}
    }
    // Freeze row positions while browsing a recency-ordered list.
    private(set) var visibleOrder=[String]()
    mutating func restore(_ ids:Set<String>) {
        var seen=Set<String>()
        recent=Array((UserDefaults.standard.stringArray(forKey:Self.historyKey) ?? [])
            .filter{ids.contains($0) && seen.insert($0).inserted}.prefix(30))
        refresh()
    }
    mutating func refresh() {visibleOrder=recent}
    mutating func visit(_ id:String,freeze:Bool) {
        if recent.first==id {return}
        recent=[id]+recent.filter{$0 != id}.prefix(29)
        if !freeze {refresh()}
        else {
            visibleOrder.removeAll{!recent.contains($0)}
            if !visibleOrder.contains(id) {visibleOrder.insert(id,at:0)}
        }
    }
    mutating func forget(_ id:String) {
        recent.removeAll{$0==id}
        visibleOrder.removeAll{$0==id}
    }
}

extension Reader {
    func quickResults(_ query:String)->[Paper] {
        let words=Self.searchWords(query)
        let first=browser.recent.compactMap { id in papers.first{$0.id==id} }
        if words.isEmpty && !first.isEmpty {return first}
        let ids=Set(browser.recent)
        return (first+papers.filter{!ids.contains($0.id)}).filter{matchesWords($0,words)}
    }

    static func searchWords(_ search:String)->[Substring] {
        let query=search.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !query.isEmpty else {return []}
        return PaperSummary.fold(IdentifierKind.doi.value(query) ?? IdentifierKind.arxiv.value(query) ?? query)
            .split(whereSeparator:\.isWhitespace)
    }

    private func matchesWords(_ paper:Paper,_ words:[Substring])->Bool {
        if words.isEmpty {return true}
        let index=summaries[paper.id]?.index ?? PaperSummary.fold(paper.title)
        return words.allSatisfy {index.contains($0)}
    }

    var libraryResults:[Paper] {
        let words=Self.searchWords(search)
        let later = organizer.later ?? []
        let saved = Set(later)
        let criteria = filters
        let items = papers.filter { paper in
            let id = paper.id
            guard (scope == "later" ? saved.contains(id) : matches(id,scope)),
                  matchesWords(paper,words) else { return false }
            if criteria.isEmpty { return true }
            return criteria.accepts(id, year: summaries[id]?.year, organizer: organizer,
                saved: saved.contains(id), indexed: indexedIDs.contains(id), content: contentFlags[id] ?? [])
        }
        if scope == "later" {
            let lookup = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            return later.compactMap { lookup[$0] }
        }
        let order=scope=="recent" ? LibraryOrder.recent:browser.order
        let ascending=scope != "recent" && browser.ascending
        let rank=Dictionary(uniqueKeysWithValues:browser.visibleOrder.enumerated().map{($1,$0)})
        func before<T:Comparable>(_ a:T?,_ b:T?)->Bool {
            guard let a else {return false}
            guard let b else {return true}
            return ascending ? a<b:a>b
        }
        let records=summaries
        return items.sorted { a,b in
            switch order {
            case .imported: return before(records[a.id]?.imported,records[b.id]?.imported)
            case .year: return before(records[a.id]?.year,records[b.id]?.year)
            case .recent: return before(rank[a.id].map { -$0 },rank[b.id].map { -$0 })
            case .title:
                let result=a.title.localizedStandardCompare(b.title)
                return ascending ? result == .orderedAscending:result == .orderedDescending
            }
        }
    }

    func locateCurrent() {
        returnToLibrary()
        guard let id=current else {showNotice("请先打开一篇论文");return}
        if !matches(id,scope) {changeScope("all")}
        if !libraryResults.contains(where:{$0.id==id}) { search=""; filters = LibraryFilters() }
        columns = .all
        locateRequest += 1
    }
    func recordReading() {
        guard let id=current, browser.recent.first != id else {return}
        browser.visit(id,freeze:scope=="recent" || browser.order == .recent)
    }
    func quickOpen(_ paper:Paper) {
        select(paper.id,preserveScope:true)
        if current==paper.id {
            recordReading()
            switching=false
        }
    }
}
