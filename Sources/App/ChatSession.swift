import SwiftUI
import PDFKit

@MainActor final class AskPDFView:PDFView {
    let linkDelegate = PDFLinkDelegate()
    let highlights=HighlightController()
    weak var citationReader: Reader?
    weak var citationPopover: NSPopover?
    var referenceEntry: PublicationReference?
    let linkHover = LinkHover()
    override var document: PDFDocument? {
        willSet {
            referenceEntry = nil
            linkHover.removeFromSuperview()
            citationPopover?.close()
        }
    }
    private(set) var resizing=false
    override func setFrameSize(_ newSize:NSSize) {
        if newSize != frame.size {highlights.dismiss();linkHover.removeFromSuperview();citationPopover?.close()}
        let previous=resizing
        resizing=true
        defer {resizing=previous}
        super.setFrameSize(newSize)
    }
    var activate:(()->Void)?
    var zoomEnded:(()->Void)?
    override func mouseDown(with event:NSEvent) { activate?();super.mouseDown(with:event) }
    override func scrollWheel(with event:NSEvent) { linkHover.removeFromSuperview();activate?();super.scrollWheel(with:event) }
    override func magnify(with event:NSEvent) {activate?();super.magnify(with:event);if event.phase == .ended {zoomEnded?()}}
    // PDFKit routes contextual clicks to private document subviews as well.
    private var contextMonitor:Any?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let contextMonitor {NSEvent.removeMonitor(contextMonitor);self.contextMonitor=nil}
        guard window != nil else {citationPopover?.close();return}
        contextMonitor=NSEvent.addLocalMonitorForEvents(matching:[.rightMouseDown,.rightMouseUp,.leftMouseDown,.mouseMoved,.keyDown]) { [weak self] event in
            guard let self, self.citationReader?.discovering != true else {return event}
            if event.type == .keyDown {
                if event.keyCode == 53, self.citationPopover?.isShown == true { self.citationPopover?.close(); return nil }
                return event
            }
            if event.type == .leftMouseDown || event.type == .rightMouseDown,
               let popover = self.citationPopover, event.window !== popover.contentViewController?.view.window {
                popover.close()
            }
            guard let window=self.window,event.window === window else { return event }
            guard let content=window.contentView,
                  let hit=content.hitTest(content.superview?.convert(event.locationInWindow,from:nil) ?? event.locationInWindow),
                  hit === self || hit.isDescendant(of:self) else {
                if event.type == .mouseMoved { self.linkHover.removeFromSuperview() }
                return event
            }
            if event.type == .mouseMoved {
                self.hoverCitation(at:self.convert(event.locationInWindow,from:nil))
                return event
            }
            if event.type == .leftMouseDown, !event.modifierFlags.contains(.control) {
                guard event.clickCount == 1 else { return event }
                return self.presentCitation(at:self.convert(event.locationInWindow,from:nil)) ? nil : event
            }
            self.highlights.dismiss()
            return nil
        }
    }
    deinit {if let contextMonitor {NSEvent.removeMonitor(contextMonitor)}}
    override func menu(for event:NSEvent)->NSMenu? {nil}
    override func rightMouseDown(with event:NSEvent) {highlights.dismiss()}

}

@MainActor final class ChatSession:ObservableObject {
    static let file=Library.root.appendingPathComponent("Conversations.json")
    @Published var history=Library.load(file,fallback:[Conversation]())
    @Published var thread=Conversation(range:.current,ids:[])
    @Published var draft=""
    @Published var keywords=""
    @Published var status=""
    @Published var partial=""
    @Published var message=""
    @Published var online=false
    @Published var focus:SourceLink?
    @Published var reading:ReadingContext?
    @Published var back:ReadingPlace?
    @Published var work:Task<Void,Never>?
    var busy:Bool {work != nil}
    var keep:Bool {UserDefaults.standard.object(forKey:"chat.keep") as? Bool ?? true}

    func change(_ next:Conversation) {
        guard !busy else {return}
        thread=next
        draft=""; keywords=""; online=false; focus=nil; reading=nil; message=""; back=nil
    }
    func open(_ id:String?) {
        let ids=id.map{[$0]} ?? []
        let range=id == nil ? ChatRange.library:ChatRange(rawValue:UserDefaults.standard.string(forKey:"chat.range") ?? "") ?? .current
        let scope=range == .library ? []:ids
        change(history.first{$0.ids==scope && $0.range==range} ?? Conversation(range:range,ids:scope))
    }
    func useLibraryIfIdle() {
        guard !busy, thread.range != .library else { return }
        let text = draft
        let terms = keywords
        let web = online
        open(nil)
        draft = text
        keywords = terms
        online = web
    }
    func persist() {
        do {try Library.save(history,to:Self.file)}
        catch {message="会话保存失败 · "+error.localizedDescription}
    }
    func save() {
        guard keep else {return}
        history.removeAll{$0.id==thread.id}
        history.insert(thread,at:0)
        persist()
    }
    func erase(_ id:UUID?=nil) {
        history.removeAll{id==nil || $0.id==id}
        if id==nil || id==thread.id {change(Conversation(range:thread.range,ids:thread.ids))}
        persist()
    }
    func removeReferences(_ id:String) {
        func involves(_ c:Conversation)->Bool {
            c.ids.contains(id) || c.turns.contains{$0.sources.values.contains{$0.document==id}}
        }
        history.removeAll(where:involves)
        if involves(thread) {thread=Conversation(range:.library,ids:[]);focus=nil;reading=nil;draft=""}
        persist()
    }
    func stop() { work?.cancel() }
    func send(_ reader:Reader) {
        let text=draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !busy,!text.isEmpty else {return}
        guard !reader.needsSetup(.reading) else {return}
        let query=online ? keywords.trimmingCharacters(in:.whitespacesAndNewlines):""
        if online && query.isEmpty {message="请填写允许发送给 Crossref 的公开关键词。";return}
        let papers=reader.papers,session=thread,selection=focus
        let mode=EngineMode(rawValue:UserDefaults.standard.string(forKey:"chat.rank") ?? "") ?? .auto
        let detail=UserDefaults.standard.string(forKey:"chat.detail") ?? "标准"
        do {
            let client=try reader.prefs.resolve(.reading)
            let embedder=reader.prefs.ragMode == .off ? nil:try? reader.prefs.resolve(.embedding)
            var engine=ChatEngine(client:client,embedder:embedder,reorder:mode,detail:detail)
            let notes=reader.current==session.ids.first ? (reader.deepNotes.isEmpty ? reader.briefNotes:reader.deepNotes):[]
            let section=selection == nil ? ReadingContext.resolve(text,thread:session,notes:notes,active:reading):nil
            engine.readingContext=section
            engine.update={ [weak self] stage,value in await MainActor.run { [weak self] in self?.progress(stage,value) } }
            message="";status="准备证据"
            work=Task {
                defer {
                    work=nil;status="";partial=""
                    if reader.current == nil && thread.ids.contains(where: { id in !reader.papers.contains { $0.id == id } }) {
                        useLibraryIfIdle()
                    }
                }
                do {
                    let docs=try await Self.documents(papers,session)
                    var turn=try await engine.ask(text,in:session,library:docs,selection:selection,keywords:query)
                    try Task.checkCancellation()
                    if thread.title.isEmpty {thread.title=String(text.prefix(28))}
                    turn.reading=section
                    thread.turns.append(turn)
                    reading=nil
                    save()
                    draft=""; focus=nil
                } catch {message=Task.isCancelled ? "已停止":error.localizedDescription}
            }
        } catch {message=error.localizedDescription}
    }
    private func progress(_ stage:String,_ value:String) {status=stage;partial=value}
    nonisolated static func documents(_ papers:[Paper],_ chat:Conversation) async throws -> [ChatDocument] {
        var docs=[ChatDocument]()
        for p in papers {
            try Task.checkCancellation()
            if p.indexed {docs.append(.init(id:p.id,title:p.title,file:p.snapshot))}
            else if chat.range != .compare,chat.ids.contains(p.id),let pdf=PDFDocument(url:p.original) {
                let pages=(0..<pdf.pageCount).map{ParsedPage(text:pdf.page(at:$0)?.string ?? "")}
                docs.append(.init(id:p.id,title:p.title,file:p.snapshot,pages:pages))
            }
        }
        return docs
    }
}

extension Reader {
    func toggleChat() {
        if asking { asking=false; return }
        guard !needsSetup(.reading) else {return}
        if notesVisible,let current,chat.thread.ids==[current],
           [.current,.strict].contains(chat.thread.range),chat.focus==nil,chat.draft.isEmpty {
            askAbout(readingSection)
        } else {
            asking=true
        }
    }

    func askAbout(_ index:Int,excerpt:String?=nil) {
        guard let paper,notes.indices.contains(index), !needsSetup(.reading) else {return}
        asking=true
        guard !chat.busy else {return}
        if excerpt != nil && (!chat.draft.isEmpty || chat.focus != nil) {
            chat.message="已保留当前草稿或选区，请先处理后再引用选文。"
            return
        }
        let context=ReadingContext(document:paper.id,note:notes[index])
        if !context.applies(to:chat.thread) {
            guard chat.draft.isEmpty,chat.keywords.isEmpty,chat.focus==nil else {
                chat.message="请先处理当前草稿，再切换到这篇论文。"
                return
            }
            chat.change(chat.history.first { $0.range == .current && $0.ids == [paper.id] }
                        ?? Conversation(range:.current,ids:[paper.id]))
        }
        chat.focus=nil
        chat.message=""
        chat.reading=context
        if let excerpt {
            chat.draft="关于「"+String(excerpt.prefix(800))+"」，"
        }
    }

    func askAnnotation(_ row:AnnotationRow) {
        guard let paper, !needsSetup(.reading) else {return}
        guard !chat.busy else {showNotice("请等待当前回答完成");return}
        let draft=chat.draft
        if chat.thread.ids != [paper.id] || ![.current,.strict].contains(chat.thread.range) {
            chat.change(chat.history.first{$0.range == .current && $0.ids==[paper.id]} ?? Conversation(range:.current,ids:[paper.id]))
        }
        chat.draft=draft
        chat.reading=nil
        chat.message=""
        chat.focus=SourceLink(document:paper.id,title:paper.title,page:row.page,
                              excerpt:String(row.entry.text.prefix(1200)),kind:row.translated ? "中文选区":"选区")
        asking=true
    }

    func returnToExcerpt(_ source:SourceLink) {
        let translated=source.kind=="中文选区"
        if current==source.document {
            let hits=annotationRows(scope:translated ? .chinese:.original).filter {
                $0.page==source.page && String($0.entry.text.prefix(1200))==source.excerpt
            }
            if hits.count==1 {locateAnnotation(hits[0]);return}
        }
        visit(source,translated:translated)
    }

    func visit(_ source:SourceLink,translated:Bool) {
        guard let target=papers.first(where:{$0.id==source.document}) else {chat.message="来源已删除";return}
        guard (0..<target.pages).contains(source.page) else {chat.message="无法定位页面";return}
        let previous = place
        if current != target.id {select(target.id,fromChat:true)}
        guard current == target.id else {chat.message="无法打开来源论文";return}
        if chat.back == nil { chat.back = previous }
        if let previous { trail.record(previous) }
        guard let originalPage=original?.page(at:source.page) else {chat.message="无法定位页面";return}
        if dual && previous?.id == target.id {
            activate(translated ? second : sourceView)
        } else {
            switchPDF(translated ? .chinese:.original)
        }
        guard (activePDF === second) == translated else {chat.message="译文暂不可用，请查看原文";return}
        let fromChinese=source.kind=="中文选区"
        let base=fromChinese ? second.document?.page(at:source.page):originalPage
        let ref=Analysis.locate(base ?? originalPage,parsed:ParsedPage(text:""),index:source.page,quote:source.navigationQuote)
        if translated != fromChinese {
            if fromChinese && translationMap==nil {translationMap=target.verifiedMap()}
            if let mapped=translationMap?.resolve(source.navigationQuote,page:source.page,reverse:fromChinese) ?? translationMap?.resolve(source.excerpt,page:source.page,reverse:fromChinese) {
                reveal(mapped)
                chat.message="已定位到排版对应段落"
                return
            }
            if let page=activePDF.document?.page(at:source.page) {
                let lines=Analysis.lines(page)
                let texts=lines.map{$0.string ?? ""}
                if let r=ParallelAnchor.locate(source.navigationQuote,lines:texts) ?? ParallelAnchor.locate(source.excerpt,lines:texts) {
                    let crop=page.bounds(for:.cropBox)
                    let b=lines[r].reduce(CGRect.null){$0.union($1.bounds(for:page))}.intersection(crop)
                    if !b.isNull,crop.width>0,crop.height>0 {
                        let box=[(b.minX-crop.minX)/crop.width,(crop.maxY-b.maxY)/crop.height,b.width/crop.width,b.height/crop.height]
                        reveal(Citation(page:source.page,quote:nil,rect:box.map{Double($0)},start:r.lowerBound,end:r.upperBound),exactLines:true)
                        chat.message="已按共同术语或数值定位，请核对上下文"
                        return
                    }
                }
            }
            let approximate=Citation(page:ref.page,quote:nil,rect:ref.rect,start:-1,end:-1)
            reveal(approximate,highlight:false)
            chat.message=ref.rect==nil ? "已定位到对应页面":"已定位到对应区域，译文排版可能有偏移"
        } else {
            reveal(ref,exactLines:true)
            chat.message=ref.rect==nil ? "原句未匹配，已定位到对应页面":""
        }
    }
}
