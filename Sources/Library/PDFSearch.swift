import PDFKit
import SwiftUI

enum PDFScope:String,CaseIterable,Sendable {
    case original="原文",chinese="中文",both="全部"
}

@MainActor final class PDFSearch:ObservableObject {
    @Published var visible=false
    @Published var expanded=false
    @Published var query=""
    @Published var scope=PDFScope.original
    @Published var focus=0
    @Published private(set) var results=[PDFTextMatch]()
    @Published private(set) var selected:Int?
    @Published private(set) var running=false
    @Published private(set) var message=""
    private(set) var worker:Task<Void,Never>?
    private var revision=0
    private var marked=[(PDFView,PDFSelection)]()
    private var pageHits=[Int:[Int]]()
    deinit {worker?.cancel()}

    func clearMarks() {
        for (view,selection) in marked where view.highlightedSelections?.contains(where:{$0 === selection})==true {
            view.highlightedSelections=nil
        }
        marked.removeAll()
    }

    func reset() {
        revision+=1
        worker?.cancel()
        worker=nil
        running=false
        clearMarks()
        selected=nil
        results=[]
        pageHits=[:]
        message=""
    }

    func close() {
        reset()
        visible=false
        expanded=false
    }

    func search(_ paper:Paper) {
        reset()
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty else {return}
        running=true
        let token=revision,range=scope
        let urls=[paper.original,paper.translation]
        // Never share live PDFView documents with the worker.
        worker=Task.detached(priority:.userInitiated) { [weak self] in
            do {try await Task.sleep(for:.milliseconds(150))} catch {return}
            let docs=urls.enumerated().compactMap { i,url -> (PDFDocument,Bool)? in
                guard range == .both || (range == .chinese)==(i==1),let doc=PDFDocument(url:url) else {return nil}
                return (doc,i==1)
            }
            var empty=0
            let valid=docs.count==(range == .both ? 2:1) && docs.allSatisfy{$0.0.pageCount==paper.pages}
            if valid {
                for index in 0..<paper.pages {
                    for (doc,right) in docs {
                        guard !Task.isCancelled else {return}
                        let hits=autoreleasepool { ()->[PDFTextMatch] in
                            let text=doc.page(at:index)?.string ?? ""
                            if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {empty+=1;return []}
                            return PDFTextMatch.scan(text,page:index,query:term,translated:right)
                        }
                        if !hits.isEmpty {await self?.append(hits,token:token)}
                    }
                }
            }
            let status = !valid ? "无法读取 PDF，请重新打开论文" :
                empty==0 ? "" : empty==paper.pages*docs.count ? "此 PDF 没有可搜索的文字层":"部分页面没有文字层"
            await self?.finish(status,token:token)
        }
    }
    private func append(_ hits:[PDFTextMatch],token:Int) {
        guard token==revision,let page=hits.first?.page else {return}
        pageHits[page,default:[]].append(contentsOf:results.count..<(results.count+hits.count))
        results.append(contentsOf:hits)
    }
    private func finish(_ status:String,token:Int) {
        guard token==revision else {return}
        message=status
        running=false
    }

    func move(_ step:Int,in reader:Reader) {
        guard !results.isEmpty else {return}
        let n=results.count
        jump(((selected ?? (step>0 ? -1:0))+step+n)%n,in:reader)
    }
    func jump(_ index:Int,in reader:Reader) {
        guard results.indices.contains(index) else {return}
        let hit=results[index]
        let view=hit.translated ? reader.second:reader.sourceView
        guard reader.dual || view===reader.pdf,let page=view.document?.page(at:hit.page),
              let selection=page.selection(for:hit.range) else {return}
        clearMarks()
        let box=selection.bounds(for:page)
        reader.jump(to:page,at:CGPoint(x:box.midX,y:box.midY),in:view,padding:0.22)
        selected=index
        expanded=false
        selection.color=NSColor.systemOrange.withAlphaComponent(0.64)
        var spans=[selection]
        for i in (pageHits[hit.page] ?? []).lazy.filter({$0 != index}).prefix(200) {
            let other=results[i]
            guard other.translated==hit.translated,let span=page.selection(for:other.range) else {continue}
            span.color=NSColor.systemOrange.withAlphaComponent(0.22)
            spans.append(span)
        }
        view.highlightedSelections=spans
        marked=[(view,selection)]
        if !view.bounds.intersects(view.convert(selection.bounds(for:page),from:page)) {view.go(to:selection)}
    }
}

extension Reader {
    func showFind() {
        guard !switching,infoDraft==nil,let paper else {return}
        let side:PDFScope=activePDF === second ? .chinese:.original
        if !find.visible || (find.scope != .both && side != find.scope) {
            find.scope=side
            find.search(paper)
        }
        find.visible=true
        find.focus+=1
    }
    func findNext(_ step:Int) {
        if find.visible {find.move(step,in:self)}
        else {showFind()}
    }
}
