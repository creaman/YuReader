import PDFKit
import CryptoKit

@main @MainActor struct HighlightTests {
    struct Item:Decodable {let file,hash:String;let scan:Bool}
    static func ms()->Double {ProcessInfo.processInfo.systemUptime*1000}
    static func hash(_ url:URL)throws->Data {Data(SHA256.hash(data:try Data(contentsOf:url)))}
    static func main() async throws {
        setbuf(stdout,nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        precondition(Library.root.path==ProcessInfo.processInfo.environment["TEST_LIBRARY"])
        let dir=URL(fileURLWithPath:CommandLine.arguments[1])
        let pairs=URL(fileURLWithPath:CommandLine.arguments[2])
        let list=try JSONDecoder().decode([Item].self,from:Data(contentsOf:dir.appendingPathComponent("manifest.json")))
        let r=Reader()
        r.prefs.addService(.openAI)
        r.prefs.connections[0].sealedKey = Data([1])
        r.add(list.map{dir.appendingPathComponent($0.file)},to:"all")
        await r.importTask?.value
        r.clearSelection()
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        for (i,v) in [r.sourceView,r.second].enumerated() {
            window.contentView!.addSubview(v)
            v.frame=NSRect(x:i*590,y:0,width:580,height:650)
        }
        defer {withExtendedLifetime(window){}}
        var count=0,paired=0,scans=0
        for item in list {
            let p=r.papers.first{$0.id==item.hash}!
            let url=pairs.appendingPathComponent((item.file as NSString).lastPathComponent).deletingPathExtension().appendingPathComponent("result.mono.pdf")
            if FileManager.default.fileExists(atPath:url.path) {
                try FileManager.default.copyItem(at:url.resolvingSymlinksInPath(),to:p.translation)
                paired+=1
            }
            r.select(p.id)
            if p.translated {r.switchPDF(.comparison)}
            r.layoutPDFs()
            var expected=[[TextHighlight]]()
            for s in 0...(p.translated ? 1:0) {
                let view=s==0 ? r.sourceView:r.second
                let h=view.highlights,doc=view.document!,page=doc.page(at:0)!
                precondition(h.records.isEmpty)
                let path=s==0 ? p.original:p.translation
                let before=try hash(path)
                if item.scan && s==0 {
                    view.currentSelection=page.selection(for:page.bounds(for:.mediaBox))
                    h.presentSelection()
                    precondition(h.toolbar==nil)
                    expected.append([]);scans+=1
                    print("SCAN",p.id)
                    continue
                }
                let text=page.string ?? ""
                guard let range=text.range(of:"[一-龥]{2,10}|[A-Za-z]{4,18}",options:.regularExpression),
                      let selection=page.selection(for:NSRange(range,in:text)) else {fatalError(item.file)}
                view.go(to:selection)
                let base=page.annotations.count
                var latency=0.0,save=0.0
                for color in HighlightColor.allCases {
                    view.currentSelection=selection
                    let t=ms()
                    h.presentSelection()
                    latency=max(latency,ms()-t)
                    guard let b=h.toolbar?.subviews.compactMap({$0 as? NSButton}).first(where:{$0.tag==color.rawValue}) else {fatalError("no toolbar "+item.file)}
                    let start=ms()
                    _ = b.sendAction(b.action!,to:b.target)
                    save=max(save,ms()-start)
                    precondition(h.records.count==1 && h.records.first?.color==color)
                    precondition(h.records[0].text==selection.string && h.records[0].lines.first?.page==0)
                    precondition(page.annotations.count==base+h.records[0].lines.count)
                }
                // Reopening the same cached PDF must not grow PDFKit's change history.
                let marks=page.annotations
                for _ in 0..<3 {
                    h.detach()
                    h.attach(p,translated:s==1)
                    precondition(marks.count==page.annotations.count)
                    precondition(zip(marks,page.annotations).allSatisfy { $0 === $1 })
                }
                view.highlightedSelections=[selection]
                view.highlightedSelections=nil
                view.scaleFactor *= 1.08
                view.go(to:selection)
                precondition(page.annotations.last?.bounds==h.records[0].lines.last?.rect)
                view.currentSelection=selection
                h.presentSelection();h.commit(nil)
                precondition(h.records.isEmpty && page.annotations.count==base)
                view.currentSelection=selection
                h.presentSelection();h.commit(s==0 ? .yellow:.green)
                precondition(h.records.count==1)
                let baseEntry=h.records[0]
                let session=UUID()
                var note=baseEntry
                note.note="第一行"
                precondition(h.replace(note.id,with:note,session:session))
                note.note="第一行\n第二行 · "+p.id+" / "+String(s)
                precondition(h.replace(note.id,with:note,session:session))
                r.annotationHistory.step(redo:false)
                precondition(h.records==[baseEntry])
                r.annotationHistory.step(redo:true)
                precondition(h.records==[note])
                precondition(h.replace(note.id,with:nil))
                precondition(h.records.isEmpty)
                r.annotationHistory.step(redo:false)
                precondition(h.records==[note])
                let startList=ms()
                let rows=r.annotationRows(scope:s==0 ? .original:.chinese)
                let listMS=ms()-startList
                precondition(rows.count==1 && rows[0].entry==note)
                if p.pages>1 {r.goActive(1,in:view)}
                let startJump=ms()
                r.locateAnnotation(rows[0])
                let jumpMS=ms()-startJump
                precondition(r.activePDF===view && r.activePage==0 && view.bounds.intersects(view.convert(note.lines[0].rect,from:page)))
                r.chat.draft="解释这里"
                r.askAnnotation(rows[0])
                guard let focus=r.chat.focus else {fatalError("Missing focus")}
                precondition(r.asking && focus.excerpt==note.text && focus.document==p.id && focus.page==0)
                precondition(focus.kind==(s==1 ? "中文选区":"选区") && r.chat.draft=="解释这里")
                precondition(!focus.excerpt.contains("第二行"))
                let dual=r.dual
                r.returnToExcerpt(focus)
                precondition(r.activePDF===view && r.dual==dual)
                r.asking=false
                r.chat.draft=""
                r.chat.focus=nil
                print("NOTE",p.id,s,listMS,jumpMS)
                expected.append(h.records)
                let after=try hash(path)
                precondition(before==after)
                print("MARK",p.id,s,latency,save)
                count+=1
            }
            r.clearSelection()
            r.select(p.id)
            if p.translated {r.switchPDF(.comparison)}
            for (s,saved) in expected.enumerated() {
                let v=s==0 ? r.sourceView:r.second
                precondition(v.highlights.records==saved)
                for entry in saved {for part in entry.lines {
                    precondition(v.document!.page(at:part.page)!.annotations.contains{$0.bounds==part.rect})
                }}
            }
            if p.translated {
                let translated=r.second.highlights
                let translatedDoc=r.second.document!
                var long:TextHighlight?
                for index in 0..<min(p.pages,5) {
                    let page=translatedDoc.page(at:index)!
                    guard let text=page.string else {continue}
                    for line in text.components(separatedBy:.newlines) where line.count>16 {
                        guard let sel=page.selection(for:(text as NSString).range(of:line)),
                              let candidate=TextHighlight(sel,in:translatedDoc),
                              AnnotationStore.relocate(candidate,in:translatedDoc) != nil else {continue}
                        long=candidate
                        break
                    }
                    if long != nil {break}
                }
                guard var valid=long else {fatalError("no unique text "+item.file)}
                valid.note="保留备注"
                precondition(translated.replace(valid.id,with:valid))
                let old=translated.records
                let short=old[0]
                r.askAnnotation(AnnotationRow(entry:short,translated:true))
                let pdf=try Data(contentsOf:p.translation)
                var changed=pdf
                changed.append(Data("\n% test revision\n".utf8))
                try changed.write(to:p.translation,options:.atomic)
                r.translationReady(p)
                precondition(r.chat.focus==nil && r.dual)
                precondition(translated.records.contains{$0.id==valid.id && $0.note==valid.note})
                precondition(!translated.records.contains{$0.id==short.id})
                let archived=r.archivedAnnotations()
                r.changeScope("annotations")
                let indexed=r.marks.results.filter{$0.id.paper==p.id && $0.id.translated}
                precondition(indexed.filter{$0.id.uuid==valid.id}.count==1)
                precondition(indexed.contains{$0.id.uuid==valid.id && !$0.archived})
                let missing=indexed.first{$0.id.uuid==short.id}!
                precondition(missing.archived && r.openMark(missing)==nil)
                r.changeScope("all")
                precondition(archived.contains(short))
                precondition(!archived.contains(valid))
                let page=r.second.document!.page(at:0)!
                let text=page.string! as NSString
                r.second.currentSelection=page.selection(for:NSRange(location:0,length:min(text.length,14)))
                precondition(r.reconnect(short))
                precondition(translated.records.contains{$0.id==short.id && $0.note==short.note})
                r.annotationHistory.step(redo:false)
                precondition(!translated.records.contains{$0.id==short.id})
                try pdf.write(to:p.translation,options:.atomic)
                r.translationReady(p)
                precondition(translated.records==old)
                print("VERSION",p.id)
                r.asking=false
            }
            r.clearSelection()
            precondition(!r.annotationHistory.canUndo && !r.annotationHistory.canRedo)
            print("RESTORE",p.id)
            try await Task.sleep(for:.milliseconds(10))
        }
        precondition(count==46 && paired==18 && scans==2)
        r.changeScope("annotations")
        let catalog=r.marks
        let all=catalog.results
        precondition(all.count==catalog.count && Set(all.map(\.id)).count==all.count)
        for mark in all where !mark.archived {
            guard let entry=r.openMark(mark) else {fatalError("Missing library mark")}
            precondition(r.scope=="annotations" && r.current==mark.id.paper && entry.id==mark.id.uuid)
            precondition(r.activePDF === (mark.id.translated ? r.second:r.sourceView))
        }
        let keep=r.current
        catalog.query=all[0].id.paper
        precondition(!catalog.results.isEmpty && catalog.results.allSatisfy{$0.id.paper==all[0].id.paper})
        let first = all[0]
        catalog.query = first.id.paper + "  " + String(first.row.entry.text.prefix(5))
        precondition(catalog.results.contains { $0.id == first.id })
        catalog.query = first.id.paper + " 不存在的备注关键词"
        precondition(catalog.results.isEmpty)
        catalog.query=""
        catalog.filter=MarkFilter(translated:true,notesOnly:true)
        precondition(!catalog.results.isEmpty && catalog.results.allSatisfy{$0.id.translated && $0.row.entry.note != nil})
        catalog.filter=MarkFilter()
        precondition(r.current==keep)
        print("CATALOG",all.count)
        r.changeScope("all")
        r.clearSelection()
        let paper=r.papers.first{(try? MetadataStore.load($0)?.originalFilename)=="Adam.pdf"}!
        r.select(paper.id);r.switchPDF(.comparison);r.layoutPDFs()
        let v=r.sourceView,h=v.highlights,doc=v.document!
        r.switchPDF(.original)
        r.layoutPDFs()
        let rows=r.annotationRows()
        precondition(rows.count==3)
        r.locateAnnotation(rows.first{$0.translated}!)
        precondition(r.chinese && !r.dual)
        r.navigate(forward:false)
        precondition(!r.chinese && !r.dual)
        r.changeLayout(true)
        let two=v.scaleFactor
        precondition(v.displayMode == .twoUpContinuous)
        let width=v.convert(doc.page(at:0)!.bounds(for:.mediaBox),from:doc.page(at:0)!).width
        precondition(width*2<v.bounds.width)
        r.didScroll(v)
        r.layoutPDFs()
        precondition(abs(v.scaleFactor-two)<0.001)
        r.nudgeZoom(1.2)
        precondition(abs(v.scaleFactor-two*1.2)<0.001)
        r.setZoom(1,whole:true)
        precondition(v.scaleFactor<=two+0.001)
        let size=v.frame.size
        v.setFrameSize(NSSize(width:1000,height:340))
        r.fitLayout()
        let fitted=v.scaleFactor
        let fittedRect=v.convert(doc.page(at:0)!.bounds(for:v.displayBox),from:doc.page(at:0)!)
        precondition(fittedRect.width*2<=v.bounds.width && fittedRect.height<=v.bounds.height)
        r.setZoom(1)
        precondition(v.scaleFactor>fitted)
        r.fitLayout()
        precondition(abs(v.scaleFactor-fitted)<0.001)
        print("PASS fit spread",fittedRect.size)
        v.setFrameSize(size)
        r.switchPDF(.comparison);r.layoutPDFs()
        precondition(v.displayMode == .singlePageContinuous && r.second.displayMode == .singlePageContinuous)
        if r.synced {r.toggleSync()}
        r.goActive(3,in:v)
        r.locateAnnotation(rows.first{$0.translated}!)
        precondition(r.rightActive && r.page==3 && r.activePage==0)
        r.toggleSync()
        r.changeLayout(false)
        r.goActive(0,in:v)
        print("PASS layout, language, navigation and independent comparison",two,width)
        let orig=doc.page(at:0)!,second=doc.page(at:1)!
        let across=doc.selection(from:orig,atCharacterIndex:orig.numberOfCharacters-180,to:second,atCharacterIndex:150)!
        v.go(to:across);v.currentSelection=across;h.presentSelection();h.commit(.blue)
        precondition(Set(h.records.last!.lines.map(\.page))==[0,1])
        print("PASS multiline and cross-page")
        let previousMarks=r.second.highlights.records
        let translation=try Data(contentsOf:paper.translation)
        try Data(contentsOf:paper.original).write(to:paper.translation,options:.atomic)
        r.translationReady(paper)
        precondition(r.second.highlights.records==previousMarks.compactMap { AnnotationStore.relocate($0,in:r.second.document!) })
        try translation.write(to:paper.translation,options:.atomic)
        r.translationReady(paper)
        precondition(r.second.highlights.records.count==2)
        print("PASS replacement and restore")
        let url=paper.directory.appendingPathComponent("Highlights.json")
        h.detach()
        let corrupt=Data("{".utf8)
        try corrupt.write(to:url,options:.atomic)
        h.attach(paper,translated:false)
        precondition(h.records.count==2 && h.records.last?.color == .blue)
        h.detach()
        try corrupt.write(to:AnnotationStore.backup(url),options:.atomic)
        try corrupt.write(to:url,options:.atomic)
        h.attach(paper,translated:false)
        v.currentSelection=across;h.presentSelection();h.commit(.yellow)
        let kept=try Data(contentsOf:url)
        precondition(kept==corrupt && h.records.isEmpty && r.error != nil)
        print("PASS corrupt data protected")
        var sample=[TextHighlight]()
        for p in 0..<doc.pageCount {
            let page=doc.page(at:p)!
            let text=page.string ?? ""
            let matches=try NSRegularExpression(pattern:"[A-Za-z]{4,15}").matches(in:text,range:NSRange(text.startIndex...,in:text))
            for m in matches.prefix(50) {
                if let selection=page.selection(for:m.range),let entry=TextHighlight(selection,in:doc) {sample.append(entry)}
            }
            if sample.count>=500 {break}
        }
        sample=Array(sample.prefix(500))
        precondition(sample.count==500)
        try Library.save(sample,to:url)
        let t=ms()
        h.attach(paper,translated:false)
        let load=ms()-t
        print("LOAD",h.records.count,load)
        precondition(h.records==sample)
        let started=ms()
        let entries=r.annotationRows(scope:.original)
        let duration=ms()-started
        precondition(entries.count==500 && duration<250)
        var jumps=[Double]()
        for row in entries.reversed() {
            let time=ms()
            r.locateAnnotation(row)
            jumps.append(ms()-time)
            let part=row.entry.lines[0]
            precondition(r.activePage==part.page && v.bounds.intersects(v.convert(part.rect,from:doc.page(at:part.page)!)))
        }
        print("LIST",entries.count,duration,jumps.sorted()[474])
        precondition(jumps.sorted()[474]<=200)
        let selection=orig.selection(for:NSRange(location:0,length:40))!
        v.go(to:selection)
        var times=[Double]()
        for i in 0..<1000 {
            v.currentSelection=selection
            h.presentSelection()
            precondition(h.toolbar != nil)
            let start=ms()
            h.commit(i%4==3 ? nil:HighlightColor.allCases[i%4])
            times.append(ms()-start)
            precondition(h.records.count==(i%4==3 ? 500:501))
            if i%10==0 {try await Task.sleep(for:.milliseconds(2))}
        }
        let restored=try JSONDecoder().decode([TextHighlight].self,from:Data(contentsOf:url))
        precondition(restored==sample)
        print("STRESS",times.count,times.sorted()[949],times.max()!)
        precondition(load<=500 && times.max()!<=100)
    }
}
