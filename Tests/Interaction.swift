import SwiftUI
import WebKit
import PDFKit

@main struct Interaction {
    @MainActor static func main() async throws {
        setbuf(stdout,nil)
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        let root=Library.root.deletingLastPathComponent()
        let folder=URL(fileURLWithPath:CommandLine.arguments[1])
        let template=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/reader.html")
        let reader=Reader()
        guard let pdf=PDFDocument(url:folder.appendingPathComponent("paper.pdf")), pdf.pageCount>=10 else { throw ReaderError("需要至少十页的 PDF。") }
        let doc=Paper(id:"sandbox",title:"Sample & Guide",pages:pdf.pageCount)
        let file=FileManager.default
        precondition(Library.root.path == ProcessInfo.processInfo.environment["TEST_LIBRARY"])
        try file.createDirectory(at:doc.directory,withIntermediateDirectories:true)
        let source=folder.appendingPathComponent("paper.pdf")
        if !file.fileExists(atPath:doc.original.path) {try file.copyItem(at:source,to:doc.original)}
        reader.papers=[doc];reader.current=doc.id;reader.original=PDFDocument(url:doc.original)
        let popup=DownloadPopup()
        let longTitle = String(repeating:"中文论文",count:100)
        let files = DownloadFormat.allCases.map { $0.filename(longTitle) }
        precondition(Set(files).count == files.count && files.allSatisfy { $0.utf8.count <= 225 })
        precondition(DownloadFormat.quickMD.filename(longTitle).hasSuffix(" - 速读.md"))
        precondition(DownloadFormat.original.filename(" ... ")=="YuReader.pdf")
        precondition(!DownloadFormat.deep.filename(".a/b:c").contains("/"))
        reader.showSavedFile(root.appendingPathComponent("测试.md"))
        guard case .reveal(let destination)?=reader.notice?.action, destination.lastPathComponent=="测试.md" else {fatalError()}
        reader.notice=nil
        print("PASS unique long names, visible fallback and Finder destination")
        func check(_ states:[Bool]) {
            let menu=popup.makeMenu(reader)
            precondition(menu.items.count==8 && menu.items[2].isSeparatorItem && menu.items[5].isSeparatorItem)
            let options=menu.items.filter{!$0.isSeparatorItem}
            precondition(options.map(\.title)==["原文","中文译文","速读","精读","批注与备注 · Markdown","论文引用 · BibTeX"])
            precondition(options.map(\.isEnabled)==states+[false,true])
            for item in options {
                precondition(item.image?.isValid == true)
                for leaf in item.submenu?.items ?? [item] where leaf.isEnabled {
                    precondition(leaf.image?.isValid == true)
                    leaf.menu!.performActionForItem(at:leaf.menu!.index(of:leaf))
                    precondition(popup.selection == DownloadFormat(rawValue:leaf.tag))
                }
            }
        }
        let quick:[Note]=Library.load(folder.appendingPathComponent("quick.notes.json"),fallback:[])
        let deep:[Note]=Library.load(folder.appendingPathComponent("deep.notes.json"),fallback:[])
        check([true,false,false,false])
        reader.briefNotes=Array(quick.dropLast());check([true,false,false,false])
        reader.briefNotes=quick;check([true,false,true,false])
        reader.briefNotes=[];reader.deepNotes=deep;check([true,false,false,true])
        let translated=ProcessInfo.processInfo.environment["TEST_TRANSLATION"].map{URL(fileURLWithPath:$0).resolvingSymlinksInPath()} ?? source
        precondition(PDFDocument(url:translated)?.pageCount==doc.pages)
        if !file.fileExists(atPath:doc.translation.path) {try file.copyItem(at:translated,to:doc.translation)}
        if translated != source {
            precondition(!file.contentsEqual(atPath:source.path,andPath:doc.translation.path))
            print("DISTINCT translated PDF",doc.pages)
        }
        reader.available=true;reader.briefNotes=quick;check([true,true,true,true])
        print("PASS menu order, separator, native actions and SF Symbols, disabled, partial and complete")
        let active=reader.queue.enqueue(doc.id,kind:.translation){_ in try await Task.sleep(for:.seconds(120))}!
        let activeStudy=reader.queue.enqueue(doc.id,kind:.deep){_ in try await Task.sleep(for:.seconds(120))}!
        reader.queue.report(active,"生成中文排版 · 100% · 第 101–120 页")
        reader.queue.report(activeStudy,"精读 4/7")
        check([true,true,true,true])
        precondition(reader.canSwitchLanguage && !reader.canTranslate)
        var toolbarSize:NSSize?
        for appearance in [NSAppearance.Name.aqua,.darkAqua] {
            let host=NSHostingView(rootView:ActionBar().environmentObject(reader))
            host.appearance=NSAppearance(named:appearance)
            let size=host.fittingSize
            precondition(toolbarSize==nil || toolbarSize==size)
            toolbarSize=size
            print("Toolbar",size)
            precondition(size.width<=620 && size.height<=44)
        }
        for format in [DownloadFormat.original,.chinese] {
            let request=DownloadRequest(format,reader:reader)!
            let target=root.appendingPathComponent(format.filename(doc.title))
            precondition(request.source == (format == .original ? doc.original:doc.translation))
            try await request.write(to:target,template:nil)
            precondition(file.contentsEqual(atPath:request.source.path,andPath:target.path))
            print("PASS PDF export",target.lastPathComponent)
        }
        let bib = DownloadRequest(.bibtex,reader:reader)!.writing!
        let bibText = try bib.render()
        precondition(bibText.contains("Sample \\& Guide") && !bibText.contains("author ="))
        let special = Paper(id:"test",title:"50%_x & {a} #1",pages:1)
        let escaped = BibTeXExport.entry(special,metadata:nil)
        precondition(escaped.contains("50\\%\\_x \\& \\{a\\} \\#1"))
        precondition(ReadingMarkdown.literal("<img> [a](b)").contains("&lt;img&gt; \\[a\\]"))
        var annotated=quick
        annotated[0].passages[0].lessonRefs=[0,999]
        annotated[0].passages[0].anchors=[Citation(page:1,quote:"case <tag>\nnext",rect:nil,start:0,end:0)]
        let withSource=ReadingMarkdown.article(annotated,paper:doc,metadata:nil)
        precondition(withSource.contains("> 原文第 2 页 · case &lt;tag&gt;\n> next"))
        print("PASS exported case evidence keeps source pages and escaped excerpts")
        for isQuick in [true,false] {
            let writing=DownloadRequest(isQuick ? .quickMD : .deepMD,reader:reader)!.writing!
            let markdown=try writing.render()
            let edition=isQuick ? quick:deep
            precondition(edition.allSatisfy{markdown.contains("## "+ReadingMarkdown.literal($0.chapter))})
            precondition(writing.filename.hasSuffix(".md"))
            print("PASS Markdown",writing.filename,markdown.utf8.count)

            reader.selectArticle(!isQuick)
            reader.switchPDF(isQuick ? .comparison:.original)
            reader.showNotes(false)
            precondition(!reader.notesVisible && reader.quickSelected != isQuick)
            let before=reader.mode
            let format:DownloadFormat=isQuick ? .quick:.deep
            let request=DownloadRequest(format,reader:reader)!
            let target=root.appendingPathComponent(isQuick ? "quick.html":"deep.html")
            try await request.write(to:target,template:template)
            let html=try String(contentsOf:target,encoding:.utf8)
            precondition(!reader.notesVisible && reader.mode==before && reader.quickSelected != isQuick)
            precondition(html.contains(isQuick ? "论文速读":"论文精读"))
            precondition(html.contains("Sample &amp; Guide") && html.contains("preview") && !html.contains("messageHandlers"))
            precondition(!html.contains("生成精读…") && !html.contains("问 SideChat"))
            for image in html.components(separatedBy:"<figure data-original=").dropFirst() {
                let tag = image.prefix(260)
                precondition(tag.contains("width=") && tag.contains("height="))
            }
            print("PASS independent export",format.filename(doc.title),html.utf8.count)
        }
        reader.queue.cancel(active);reader.queue.cancel(activeStudy)
        func tick() async throws {try await Task.sleep(for:.milliseconds(100))}
        try await tick()
        reader.sourceView.frame=NSRect(x:0,y:0,width:580,height:640)
        reader.second.frame=reader.sourceView.frame
        reader.sourceView.document=reader.original
        reader.switchPDF(.original)
        reader.selectArticle(true,section:2)
        reader.recordSection(2,fraction:0.38)
        reader.showNotes(false)
        reader.go(4,fraction:0.31)
        reader.setZoom(1.18)
        reader.switchPDF(.comparison)
        try await tick()
        reader.toggleSync()
        try await tick()
        reader.otherPosition=PDFPosition(page:9,fraction:0.66)
        reader.layoutPDFs()
        try await tick()
        let secondPos=reader.position(in:reader.second)!
        print("Second",secondPos)
        precondition(secondPos.page==9 && abs(secondPos.fraction-0.66)<0.015)
        reader.switchPDF(.chinese)
        precondition(reader.page==9)
        reader.switchPDF(.comparison)
        precondition(reader.page==4 && reader.otherPosition?.page==9)
        reader.publish(deep,quick:false,for:doc)
        precondition(reader.quickSelected && reader.dual && reader.readingSection==2)
        reader.translationReady(doc)
        precondition(reader.dual && !reader.synced && reader.page==4)
        try Library.save(quick,to:doc.brief)
        try Library.save(deep,to:doc.notes)
        try Library.save([doc],to:Reader.indexFile)
        reader.remember()
        let saved=reader.place!
        let reopened=Reader()
        precondition(reopened.place==saved)
        precondition(reader.rightActive && reopened.rightActive)
        print("PASS reopen with independent comparison, zoom, article, section and offset")
        reader.toggleSync()
        try await tick()
        precondition(reader.position(in:reader.second)?.page==reader.page)
        for _ in 0..<10 {
            for mode in [ReadingMode.original,.chinese,.comparison] {
                reader.switchPDF(mode)
                reader.layoutPDFs()
                precondition(reader.page==9 && abs(reader.anchor.fraction-0.66)<0.02)
            }
        }
        print("PASS 30 switches + sync on/off")
        reader.switchPDF(.original)
        reader.selectArticle(true,section:3)
        reader.recordSection(3,fraction:0.46)
        reader.selectArticle(false,section:1)
        reader.recordSection(1,fraction:0.16,folds:[0,2],block:1,offset:0.4)
        reader.selectArticle(true)
        precondition(reader.readingSection==3 && reader.sectionFraction==0.46)
        reader.selectArticle(false)
        precondition(reader.readingSection==1 && reader.bookmark?.folds==[0,2])
        reader.selectArticle(true)
        print("PASS independent article bookmarks and expanded details")
        let a=reader.place!
        reader.markLocation()
        reader.selectArticle(false,section:5)
        reader.go(6,fraction:0.22,record:false)
        reader.navigate(forward:false)
        precondition(reader.place==a)
        reader.navigate(forward:true)
        precondition(!reader.quickSelected && reader.page==6 && reader.readingSection==5)
        print("PASS article and PDF back/forward")
        reader.organizer.groups=[Shelf(id:"new",name:"新分组")]
        reader.scope="all";reader.search="abc"
        let before=reader.place
        let invalid=root.appendingPathComponent("invalid.pdf")
        try Data("invalid".utf8).write(to:invalid)
        precondition(reader.importDrop([source,invalid,root.appendingPathComponent("skip.md")],to:"new"))
        await reader.importTask?.value
        precondition(reader.papers.count==2 && reader.organizer.groups[0].members.count==1)
        precondition(reader.place==before && reader.scope=="all" && reader.search=="abc")
        print("mixed",reader.notice?.message ?? "missing")
        precondition(reader.notice?.message.contains("跳过 1")==true && reader.notice?.details.contains("invalid.pdf")==true)
        precondition(reader.importDrop([source],to:"stars"))
        await reader.importTask?.value
        precondition(reader.papers.count==2 && reader.organizer.stars.count==1 && reader.place==before)
        precondition(reader.importDrop([source],to:"all",openSingle:true))
        reader.filters.later=true
        await reader.importTask?.value
        precondition(reader.filters.later && reader.place==before)
        reader.filters=LibraryFilters()
        precondition(reader.importDrop([source],to:"all",openSingle:true))
        reader.discovering=true
        await reader.importTask?.value
        precondition(reader.discovering && reader.place==before)
        reader.returnToLibrary()
        print("PASS pending import respects filters and discovery")
        precondition(reader.importDrop([source],to:"all",openSingle:true))
        await reader.importTask?.value
        precondition(reader.current != doc.id)
        reader.publish(deep,quick:false,for:doc)
        precondition(reader.notes.isEmpty)
        reader.publish(quick,quick:true,for:reader.paper!)
        precondition(!reader.notesVisible)
        reader.activateNotice(reader.notice!.action!)
        precondition(reader.notesVisible)
        reader.select(doc.id)
        precondition(reader.place==before)
        print("PASS mixed drop, group, favorite, duplicate, open, passive completion, switch back")

        reader.changeScope("stars")
        precondition(reader.current==doc.id && reader.place==before)
        reader.changeScope("new")
        precondition(reader.current==doc.id && reader.place==before)
        print("PASS changing library scope preserves active reading")
        let other=reader.papers.first(where:{$0.id != doc.id})!
        reader.prefs=Preferences()
        reader.prefs.parsing = .off
        precondition(reader.importDrop([source],to:"knowledge"))
        await reader.importTask?.value
        for _ in 0..<250 where reader.activeStudy(other.id) != nil { try await Task.sleep(for:.milliseconds(80)) }
        precondition(other.indexed && reader.indexedIDs.contains(other.id))
        precondition(!reader.enqueueIndexIfNeeded(other))
        reader.knowledgeAction(other,remove:true)
        precondition(reader.enqueueIndexIfNeeded(other))
        precondition(!reader.enqueueIndexIfNeeded(other))
        for _ in 0..<250 where reader.activeStudy(other.id) != nil { try await Task.sleep(for:.milliseconds(80)) }
        precondition(other.indexed && reader.indexedIDs.contains(other.id))
        reader.knowledgeAction(other,remove:true)
        print("PASS offline knowledge import, reuse and duplicate suppression")
        let ref=SourceLink(document:other.id,title:"Other",page:1,excerpt:"unmatched text")
        let broken=Data("truncated".utf8)
        try broken.write(to:other.original,options:.atomic)
        let fresh=Reader()
        fresh.select(doc.id)
        let previous=fresh.place
        let history=fresh.trail.past
        fresh.visit(ref,translated:false)
        precondition(fresh.current==doc.id && fresh.place==previous && fresh.trail.past==history)
        precondition(fresh.error != nil && fresh.chat.back==nil)
        fresh.error=nil
        fresh.add(source)
        await fresh.importTask?.value
        precondition(fresh.current==other.id && fresh.papers.count==2)
        precondition(file.contentsEqual(atPath:source.path,andPath:other.original.path))
        fresh.select(doc.id)
        fresh.visit(ref,translated:false)
        precondition(fresh.current==other.id && fresh.page==1 && fresh.chat.back?.id==doc.id)
        fresh.navigate(forward:false)
        precondition(fresh.current==doc.id)
        print("PASS damaged PDF, failed and successful SideChat navigation, reimport repair and return")
        var malformed = deep
        malformed[0].passages[0].illustrations = [Illustration(page:0,id:"F1",box:[],read:"",rows:nil)]
        try Library.save(malformed,to:doc.notes)
        let stored = try Data(contentsOf:doc.notes)
        fresh.select(other.id)
        fresh.select(doc.id)
        precondition(fresh.current == doc.id && fresh.original != nil && fresh.deepNotes.isEmpty)
        precondition(fresh.briefNotes == quick && fresh.notice != nil)
        let unchanged = try Data(contentsOf:doc.notes)
        precondition(unchanged == stored)
        try Library.save(deep,to:doc.notes)
        print("PASS malformed edition isolated, original and other edition readable, damaged bytes retained")
        let tasks=Data("[]".utf8)
        try tasks.write(to:Library.tasks)
        for catalog in [Reader.indexFile,Reader.groupsFile] {
            let saved=try Data(contentsOf:catalog)
            try broken.write(to:catalog,options:.atomic)
            let blocked=Reader()
            precondition(blocked.error != nil && blocked.current==nil)
            blocked.add(source)
            blocked.organize { $0.stars.insert(doc.id) }
            precondition(blocked.importTask==nil && (try? Data(contentsOf:catalog))==broken)
            precondition((try? Data(contentsOf:Library.tasks))==tasks)
            try saved.write(to:catalog,options:.atomic)
        }
        precondition(Reader().papers.count==2)
        print("PASS unreadable library and collections preserve metadata and task file")
        let originalIndex=try Data(contentsOf:Reader.indexFile)
        for invalid in [[doc,doc],[Paper(id:"..",title:"invalid",pages:1)],[Paper(id:"empty",title:"empty",pages:0)]] {
            let data=try JSONEncoder().encode(invalid)
            try data.write(to:Reader.indexFile,options:.atomic)
            let protected=Reader()
            precondition(protected.error != nil && !protected.canEditLibrary())
            precondition((try? Data(contentsOf:Reader.indexFile))==data)
        }
        try originalIndex.write(to:Reader.indexFile,options:.atomic)
        print("PASS duplicate and invalid paper records preserved without loading")
    }
}
