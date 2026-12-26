import Foundation

@main struct ImportTests {
    static func main() throws {
        let a = Shelf(name: "A"), b = Shelf(name: "B")
        let original = Paper(id: String(repeating: "a", count: 64), title: "自定义标题", pages: 10)
        let copy = Paper(id: original.id, title: "文件副本", pages: 10)
        let another = Paper(id: String(repeating: "b", count: 64), title: copy.title, pages: 15)
        var first = PaperImport(papers: [], organizer: Organizer(groups: [a,b]), destination: a.id)
        first.insert(original)
        precondition(first.papers.first(where:{$0.id==copy.id})?.title == original.title)
        precondition(first.organizer.unread == [original.id])
        first.insert(copy)
        first.insert(another)
        precondition(first.added == 2 && first.reused == 1)
        precondition(first.papers.map(\.id) == [another.id, original.id])
        precondition(first.papers[1].title == original.title)
        precondition(first.organizer.groups[0].members == [original.id, another.id])
        var queued = PaperImport(papers: [], organizer: Organizer(groups:[a]), destination:a.id, saveForLater:true)
        queued.insert(original)
        queued.insert(copy)
        precondition(queued.organizer.groups[0].members == [original.id] && queued.organizer.later == [original.id])
        precondition(queued.added == 1 && queued.reused == 1 && queued.organizer.stars.isEmpty)
        print("PASS discovery preserves group and reading list on duplicate")
        var next = PaperImport(papers: first.papers, organizer: first.organizer, destination: b.id)
        next.insert(copy)
        precondition(next.added == 0 && next.updatedGroups)
        precondition(next.papers.map(\.id) == first.papers.map(\.id))
        precondition(next.organizer.groups[0].members.contains(copy.id))
        precondition(next.organizer.groups[1].members == [copy.id])
        var again = PaperImport(papers: next.papers, organizer: next.organizer, destination: b.id)
        for _ in 0..<100 { again.insert(copy) }
        precondition(again.papers.count == 2 && !again.updatedGroups && again.selected == original.id)
        var starred = PaperImport(papers: again.papers, organizer: again.organizer, destination: "stars")
        starred.insert(copy)
        starred.insert(copy)
        precondition(starred.organizer.stars == [original.id] && starred.papers.count == 2)
        let saved = try JSONEncoder().encode(starred.organizer)
        let restored = try JSONDecoder().decode(Organizer.self, from: saved)
        let papers = next.papers
        precondition(LibrarySelection.resolve(nil,papers:[]) == .welcome)
        precondition(LibrarySelection.resolve(nil,papers:papers) == .idle)
        precondition(LibrarySelection.resolve("missing",papers:papers) == .idle)
        precondition(LibrarySelection.resolve(original.id,papers:papers) == .reading(original.id))
        print("PASS welcome, no selection, missing last paper and valid startup restoration")

        let deleted = papers.filter { $0.id != original.id }
        precondition(LibrarySelection.resolve(original.id,papers:deleted) == .idle)
        precondition(LibrarySelection.resolve(another.id,papers:deleted) == .reading(another.id))
        precondition(LibrarySelection.resolve(another.id,papers:[]) == .welcome)
        print("PASS deleting selected, unrelated and final papers without automatic selection")

        func highlight(_ id: String?, _ scope: String, indexed: Bool = false) -> String? {
            let visible = papers.filter { restored.contains($0.id,in:scope,indexed:indexed) }
            return LibrarySelection.highlighted(id,in:visible)
        }
        precondition(highlight(original.id,a.id) == original.id)
        precondition(highlight(original.id,b.id) == original.id)
        precondition(highlight(nil,b.id) == nil)
        precondition(highlight(original.id,"stars") == original.id)
        precondition(highlight(original.id,"loose") == nil)
        precondition(highlight(original.id,"knowledge") == nil)
        precondition(highlight(original.id,"knowledge",indexed:true) == original.id)
        precondition(Organizer().contains(original.id,in:"loose",indexed:false))
        print("PASS shared group membership, favorites, knowledge and ungrouped filters")

        let current = another.id
        for scope in [b.id, "stars", "knowledge", "loose"] {
            precondition(highlight(current,scope) == nil)
            precondition(LibrarySelection.resolve(current,papers:papers) == .reading(current))
        }
        precondition(LibrarySelection.highlighted(current,in:[]) == nil)
        precondition(highlight(current,a.id) == current)
        precondition(highlight(current,"all") == current)
        print("PASS reading stays independent of sidebar filtering and highlight returns on reveal")

        var loose = PaperImport(papers: starred.papers, organizer: restored, destination: "loose")
        loose.insert(copy)
        precondition(!loose.updatedGroups && loose.organizer.groups.allSatisfy { $0.members.contains(original.id) })
        let pdf = URL(fileURLWithPath:"/tmp/Paper.PDF")
        let mixed = [pdf,pdf,URL(fileURLWithPath:"/tmp/notes.txt"),URL(string:"https://example.org/x.pdf")!]
        precondition(PaperImport.pdfs(mixed) == [pdf])
        precondition(PaperImport.label(b.id,in:restored) == b.name)
        precondition(PaperImport.label("stars",in:restored) == "我的收藏")
        print("PASS mixed PDF drops, duplicate URLs and destination labels")
        print("PASS import batch, duplicate IDs, same names, cross-group reuse, stars, persistence and repeat drops")
    }
}
