import SwiftUI
import PDFKit

@main @MainActor struct LibraryBrowserTests {
    struct Item:Decodable {let file,hash:String}
    static func time()->Double {ProcessInfo.processInfo.systemUptime*1000}
    static func main() async throws {
        setbuf(stdout,nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        guard Library.root.path==ProcessInfo.processInfo.environment["TEST_LIBRARY"] else {fatalError()}
        let dir=URL(fileURLWithPath:CommandLine.arguments[1])
        let files=try JSONDecoder().decode([Item].self,from:Data(contentsOf:dir.appendingPathComponent("manifest.json")))
        let r=Reader()
        r.add(files.map{dir.appendingPathComponent($0.file)},to:"all")
        await r.importTask?.value
        let list=r.papers
        precondition(list.count==30 && Set(list.map{$0.id})==Set(files.map{$0.hash}) && r.browser.recent.isEmpty)
        let unread = list.filter { r.organizer.unread?.contains($0.id) == true }
        let keep = unread[0], other = unread[1]
        r.include(keep.id,in:"later")
        r.include(other.id,in:"later")
        r.include(keep.id,in:"later")
        r.changeScope("later")
        precondition(r.libraryResults.map{ $0.id } == [other.id,keep.id])
        r.filters.unread = true
        precondition(r.libraryResults.count == 2)
        r.star(keep.id)
        r.filters.starred = true
        precondition(r.libraryResults.map{ $0.id } == [keep.id])
        let persisted = Reader()
        precondition(persisted.organizer.later == [other.id,keep.id] && persisted.filters.isEmpty)
        r.include(keep.id,in:"later",remove:true)
        precondition(r.libraryResults.isEmpty && r.matches(keep.id,"stars"))
        r.star(keep.id)
        print("PASS later, independent favorites, intersection, ordering, restart")
        let records=try list.map{try MetadataStore.load($0)!}
        r.changeScope("stars")
        r.search="no-match"
        for (i,p) in list.enumerated() {
            let matches=r.quickResults(records[i].originalFilename)
            precondition(matches.contains{$0.id==p.id})
            r.quickOpen(p)
            precondition(r.current==p.id && r.scope=="stars" && r.search=="no-match")
            r.go(min(1,p.pages-1))
            r.setZoom(1.2)
            let old=r.place,doc=r.original
            r.locateCurrent()
            precondition(r.scope=="all" && r.search.isEmpty && old==r.place && doc===r.original)
            r.changeScope("stars")
            r.search="no-match"
            await Task.yield()
            print("OPEN",p.id)
        }
        r.changeScope("recent")
        let ids=list.reversed().map{$0.id}
        precondition(r.libraryResults.map{$0.id}==ids)
        for p in list {
            r.select(p.id)
            precondition(r.libraryResults.map{$0.id}==ids && r.page==min(1,p.pages-1) && r.zoom==1.2)
            print("RESTORED",p.id)
        }
        r.select(list[1].id)
        precondition(r.browser.recent.count==30 && r.browser.recent.first==list[1].id)
        r.changeScope("recent")
        precondition(r.libraryResults.first?.id==list[1].id)
        r.star(list[1].id)
        r.changeScope("stars")
        r.search="no-match"
        r.locateCurrent()
        precondition(r.scope=="stars" && r.search.isEmpty)
        r.changeScope("all")
        var draft=InfoDraft(list[0],records[0])
        draft.title="新标题 Test"
        try r.saveInfo(draft)
        precondition(r.quickResults("新标题").first?.title==draft.title)
        for order in LibraryOrder.allCases {
            r.browser.order=order
            for ascending in [false,true] {
                r.browser.ascending=ascending
                let sorted=r.libraryResults
                precondition(sorted.count==30)
                for (a,b) in zip(sorted,sorted.dropFirst()) {
                    let x=r.summaries[a.id]!,y=r.summaries[b.id]!
                    switch order {
                    case .title:
                        precondition(a.title.localizedStandardCompare(b.title) != (ascending ? .orderedDescending:.orderedAscending))
                    case .year:
                        if let year=y.year {precondition(x.year != nil && (ascending ? x.year!<=year:x.year!>=year))}
                    case .imported:precondition(ascending ? x.imported!<=y.imported!:x.imported!>=y.imported!)
                    case .recent:
                        let l=r.browser.recent.firstIndex(of:a.id)!,h=r.browser.recent.firstIndex(of:b.id)!
                        precondition(ascending ? l>h:l<h)
                    }
                }
                print("ORDER",order,ascending)
            }
        }
        let fresh=Reader()
        precondition(fresh.browser.recent==r.browser.recent && fresh.browser.ascending && fresh.browser.order == .title)
        var limit=fresh.browser
        limit.visit("31",freeze:false)
        precondition(limit.recent.count==30 && limit.recent.last==r.browser.recent[28])
        r.include(other.id,in:"later",remove:true)
        r.include(list[1].id,in:"later")
        r.tryRemoving(list[1],clearChat:false) { url in
            precondition(url==list[1].directory)
            try FileManager.default.moveItem(at:url,to:Library.root.appendingPathComponent("trash"))
        }
        precondition(r.current==nil && !r.browser.recent.contains(list[1].id) && r.papers.count==29)
        precondition(r.organizer.later?.isEmpty == true && Reader().organizer.later?.isEmpty == true)
        print("PASS recent, quick open, rename, sorting, locate, restart and deletion")
        for n in [500,1000] {
            var papers=[Paper]()
            for i in 0..<n {
                let j=i%list.count
                let p=Paper(id:"scale-\(i)",title:list[j].title+" \(i)",pages:list[j].pages)
                try Library.save(records[j],to:p.metadataURL)
                papers.append(p)
            }
            try Library.save(papers,to:Reader.indexFile)
            let start=time()
            let model=Reader()
            let load=time()-start
            precondition(model.papers.count==n && model.summaries.count==n)
            model.organizer.groups=[Shelf(id:"half",name:"Half",members:Set(papers.prefix(n/2).map{$0.id}))]
            model.organizer.later = papers.enumerated().filter { $0.offset % 2 == 0 }.map { $0.element.id }
            model.organizer.stars = Set(papers.prefix(n/2).map { $0.id })
            var filtering = [Double]()
            var search=[Double](),group=[Double](),sort=[Double]()
            for i in 0..<40 {
                model.changeScope("all")
                model.browser.order=LibraryOrder.allCases[i%4]
                var t=time()
                model.search=["a","gradient","模型","10.1234/abc","2024"][i%5]
                _=model.libraryResults.count
                search.append(time()-t)
                t=time()
                model.changeScope("half")
                precondition(model.libraryResults.count==n/2)
                group.append(time()-t)
                model.changeScope("all")
                t=time()
                model.browser.ascending.toggle()
                precondition(model.libraryResults.count==n)
                sort.append(time()-t)
                t=time()
                model.filters.later = true
                model.filters.starred = true
                precondition(model.libraryResults.count == n/4)
                filtering.append(time()-t)
                model.filters = LibraryFilters()
            }
            print("FILTER",n,filtering.sorted()[37])
            precondition(filtering.sorted()[37] <= 150)
            print("SCALE",n,load,search.sorted()[37],group.sorted()[37],sort.sorted()[37])
        }
    }
}
