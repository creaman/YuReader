import Foundation

@main struct TopicTests {
    @MainActor static func main() throws {
        precondition(Library.root.path == ProcessInfo.processInfo.environment["TEST_LIBRARY"])
        func paper(_ id:String,_ time:String) -> ArxivPaper {
            ArxivPaper(id:id,title:id,abstract:"",category:"",published:"2026-01-01",
                       updated:"",authors:[],submittedAt:"2026-01-01T"+time+"Z")
        }
        let row = ["paper":["id":"1412.6980","title":"Adam","summary":"Abstract"]]
        let data = try JSONSerialization.data(withJSONObject:[row,row,[:]])
        let feed = try TrendingFeed.decode(data)
        precondition(feed.papers.map(\.id) == ["1412.6980"])
        precondition((try? TrendingFeed.decode(Data("[]".utf8))) == nil)
        let home = DiscoveryHome()
        for i in 1...8 { home.record(RecentSearch(text:"Test" + String(i),field:.all,keywords:"")) }
        home.record(RecentSearch(text:"test5",field:.all,keywords:""))
        precondition(DiscoveryHome().recent.map(\.text) == ["test5","Test8","Test7","Test6","Test4"])
        home.save([])
        precondition(DiscoveryHome().recent.isEmpty)
        var cache = AbstractCache()
        for i in 0..<100 { cache.insert(String(i),for:String(i)) }
        precondition(cache.lookup("0") == "0")
        cache.insert("100",for:"100")
        precondition(cache.lookup("1") == nil && cache.lookup("0") == "0")
        let a = ResearchTopic(name:"A",field:.category,term:"cs.CL",
                              papers:[paper("2501.00001v2","01:00:00"),paper("2501.00002v1","02:00:00")])
        let b = ResearchTopic(name:"B",field:.all,term:"language",
                              papers:[paper("2501.00001v10","01:00:00")])
        let archive = TopicArchive(topics:[a,b])
        precondition(archive.latest(nil).map(\.id) == ["2501.00002v1","2501.00001v10"])
        precondition(archive.latest(a.id).last?.id == "2501.00001v2")
        let file = Library.papers.appendingPathComponent(TopicArchive.filename)
        try Library.save(archive,to:Library.root.appendingPathComponent(TopicArchive.filename))
        let shelf = TopicShelf()
        shelf.mark(b.papers)
        precondition(shelf.count(a.id) == 1 && shelf.count(b.id) == 0 && shelf.count() == 1)
        shelf.choose(.topic(a.id))
        shelf.unreadOnly = true
        shelf.selected = a.papers.first?.id
        precondition(shelf.visible.count == 2)
        shelf.remove(b.id)
        precondition(shelf.scope == .topic(a.id) && shelf.selected == a.papers.first?.id)
        shelf.selected = nil
        precondition(shelf.visible.count == 1)
        shelf.remove(a.id)
        precondition(shelf.scope == .following && shelf.visible.isEmpty)
        try Library.save(archive,to:file)
        let restored = TopicShelf()
        restored.mark(b.papers)
        restored.remove(b.id)
        precondition(TopicShelf().count() == 1)
        let broken = Data("{".utf8)
        try broken.write(to:file)
        let protected = TopicShelf()
        precondition(protected.blocked)
        protected.remove(a.id)
        let saved = try Data(contentsOf:file)
        precondition(saved == broken)
        print("PASS numeric version, same-day ordering, shared read state, retained membership, damaged archive")
    }
}
