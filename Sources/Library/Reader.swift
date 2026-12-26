import SwiftUI
import PDFKit
import WebKit
import NaturalLanguage
import CryptoKit


@MainActor final class Reader: ObservableObject {
    static let prefsFile = Library.settings.appendingPathComponent("settings.json")
    static let indexFile = Library.papers.appendingPathComponent("papers.json")
    @Published var prefs = Library.load(prefsFile, fallback: Preferences())
    @Published var papers = [Paper]()
    lazy var discovery = DiscoverySession()
    @Published var discovering = false
    @Published var inspectingReference = false
    var libraryColumns = NavigationSplitViewVisibility.automatic
    let download = PaperTransfer()
    var transferring = false
    private var libraryBlocked = false
    @Published var infoDraft:InfoDraft?
    @Published var summaries=[String:PaperSummary]()
    private var metadataObserver:NSObjectProtocol?
    @Published var current: String?
    @Published var briefNotes:[Note] = []
    @Published var deepNotes:[Note] = []
    private var briefPosition:ArticleBookmark?
    private var deepPosition:ArticleBookmark?
    var bookmark:ArticleBookmark? {
        get { quickSelected ? briefPosition : deepPosition }
        set { if quickSelected { briefPosition=newValue } else { deepPosition=newValue } }
    }
    @Published private(set) var readingSection=0
    private(set) var sectionFraction:Double=0
    @Published private(set) var readingRevision=0
    let find=PDFSearch()
    @Published var rightActive=false
    @Published var otherPosition:PDFPosition?
    var activePDF:PDFView {dual && rightActive ? second:pdf}
    var activePage:Int {dual && rightActive && !synced ? otherPosition?.page ?? page:page}
    func activate(_ view:PDFView) {
        guard dual else {return}
        guard rightActive != (view===second) else {return}
        if synced,let visible=position(in:view) {
            anchor=visible
            page=visible.page
        }
        rightActive=view===second
        remember(delayed:true)
    }
    func recordSection(_ index:Int, fraction:Double, folds:[Int]?=nil, block:Int?=nil, offset:Double?=nil) {
        guard notes.indices.contains(index),fraction.isFinite else {return}
        if readingSection != index { readingSection=index }
        sectionFraction=min(1,max(0,fraction))
        bookmark=ArticleBookmark(section:index,fraction:sectionFraction,folds:folds,block:block,offset:offset)
        remember(delayed:true)
    }
    private func restoreSection(_ saved:ReadingPlace) {
        briefPosition=saved.briefPosition
        deepPosition=saved.deepPosition
        let valid=saved.quick==quickSelected && notes.indices.contains(saved.section)
        readingSection=valid ? saved.section:0
        sectionFraction=valid ? saved.sectionFraction:0
        readingRevision += 1
    }
    @Published var quickSelected = false
    @Published var notes: [Note] = []
    @Published var page = 0
    @Published private(set) var mode = ReadingMode.original
    var chinese: Bool { mode == .chinese }
    var dual: Bool { mode == .comparison }
    @Published private var notesExpanded = true
    var complete: Bool { !notes.isEmpty && notes.count == notes.first?.topicCount }
    @Published var articleSize = min(22,max(14,UserDefaults.standard.object(forKey:"article.size") as? Int ?? 16)) {
        didSet { UserDefaults.standard.set(articleSize,forKey:"article.size") }
    }
    var notesVisible: Bool { !dual && notesExpanded && complete }
    @Published private(set) var sourceChinese = false
    var canTranslate: Bool { !sourceChinese && translationJob == nil }
    var canSwitchLanguage: Bool { available }
    var layoutPending = false
    @Published private(set) var synced = true
    func toggleSync() {
        guard dual else {return}
        if !synced && rightActive,let other=otherPosition {
            page=other.page
            anchor=(page,other.fraction)
        }
        if synced {
            let left=layoutPending ? nil:position(in:sourceView),right=layoutPending ? nil:position(in:second)
            if rightActive,let left {page=left.page;anchor=left}
            otherPosition=PDFPosition(page:right?.page ?? page,fraction:right?.fraction ?? anchor.fraction)
        } else {otherPosition=nil}
        synced.toggle()
        remember()
        scheduleLayout()
    }
    @Published var modelSettingsPage: ModelSettings.Page?

    func needsSetup(_ role:Purpose) -> Bool {
        let spec = prefs.spec(role)
        guard let service = prefs.connection(spec.connection), service.sealedKey != nil,
              (try? service.endpoint()) != nil else {
            modelSettingsPage = .services
            return true
        }
        if spec.model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            modelSettingsPage = .roles
            return true
        }
        return false
    }
    @Published var error: String?
    let queue = JobQueue(file: Library.tasks)
    @Published var showQueue = false
    var translationJob:Job? { queue.current(current,.translation) }
    @Published var available = false
    var paper: Paper? { papers.first { $0.id == current } }
    let chat=ChatSession()
    @Published var asking=false {
        didSet {
            if asking && !oldValue { readingResponder=NSApp.keyWindow?.firstResponder }
            if !asking && oldValue, let view=readingResponder as? NSView, let window=view.window, !view.isHiddenOrHasHiddenAncestor {
                window.makeFirstResponder(view)
            }
        }
    }
    private weak var readingResponder:NSResponder?
    @Published var translationRevision=0
    let annotationHistory=AnnotationHistory()
    @Published var twoPages=false
    @Published var fitPage=false
    var spread:Bool {twoPages && !dual}
    // Manual zoom changes the current scale without changing the next fit action.
    @Published private var preferredWholePage:Bool?
    var fitsWholePage:Bool {preferredWholePage ?? spread}
    func chooseFit(wholePage:Bool) {
        preferredWholePage=wholePage
        fitLayout()
    }
    func fitLayout() {
        setZoom(1,whole:fitsWholePage)
    }
    func changeLayout(_ two:Bool) {
        twoPages=two
        fitLayout()
    }
    func loadTranslationForMarks(_ paper:Paper) {
        guard current==paper.id,second.document==nil,let doc=openPDF(paper.translation),doc.pageCount==paper.pages else {return}
        second.document=doc
        second.highlights.attach(paper,translated:true)
        translationMap=paper.verifiedMap()
    }
    let sourceView = AskPDFView()
    var pdf: PDFView { chinese ? second : sourceView }
    var original: PDFDocument?
    // Keep recently drawn pages backed by their document while PDFKit
    // finishes rendering. Atomic replacement changes the file identity.
    private let documents: NSCache<NSObject,PDFDocument> = {
        let cache=NSCache<NSObject,PDFDocument>()
        cache.countLimit=8
        return cache
    }()
    // Keep a bounded set of detached documents until outstanding page draws settle.
    private var retiring=[PDFDocument]()
    private var releaseDraws:Task<Void,Never>?
    private func finishDrawing(_ views:[PDFView]) {
        for view in views {
            guard let document=view.document else {continue}
            retiring.removeAll{$0===document}
            retiring.append(document)
        }
        if retiring.count>32 {retiring.removeFirst(retiring.count-32)}
        releaseDraws?.cancel()
        releaseDraws=Task { @MainActor [weak self] in
            do {try await Task.sleep(for:.seconds(4))} catch {return}
            self?.retiring.removeAll()
        }
    }
    private func openPDF(_ url:URL) -> PDFDocument? {
        let file=URL(fileURLWithPath:url.path)
        guard let values=try? file.resourceValues(forKeys:[.fileResourceIdentifierKey]),
              let key=values.fileResourceIdentifier as? NSObject else { return PDFDocument(url:file) }
        if let document=documents.object(forKey:key) { return document }
        guard let document=PDFDocument(url:file) else { return nil }
        documents.setObject(document,forKey:key)
        return document
    }
    var translationMap:ParagraphMap?
    let second = AskPDFView()
    static let groupsFile = Library.papers.appendingPathComponent("collections.json")
    @Published var organizer = Organizer()
    @Published var columns=NavigationSplitViewVisibility.automatic
    @Published var switching=false
    @Published var locateRequest=0
    @Published var browser=LibraryBrowser()
    @Published var indexedIDs=Set<String>()
    let marks = AnnotationCatalog()
    @Published var scope = "all"
    @Published var filters = LibraryFilters()
    @Published var contentFlags = [String:Set<ContentFlag>]()
    @Published var search = ""
    @Published var notice:ReaderNotice?
    @Published private(set) var importProgress:String?
    private(set) var importTask:Task<Void,Never>?
    private var lastImport:UUID?
    private var noticeTimer: Task<Void, Never>?
    var moving = false
    var anchor: (page:Int, fraction:CGFloat) = (0,0)
    private var zoomByMode:[String:CGFloat]?
    var zoom: CGFloat = 1
    var clips: [ObjectIdentifier:NSObjectProtocol] = [:]

    deinit { if let metadataObserver {NotificationCenter.default.removeObserver(metadataObserver)} }

    init() {
        queue.setLimit(prefs.concurrency ?? 2)
        queue.onStorageError = { [weak self] error in self?.error = "队列保存失败 · " + error.localizedDescription }
        queue.onDiscard = { [weak self] job in
            guard let paper = self?.papers.first(where:{ $0.id == job.paperID }) else { return }
            let folder = paper.checkpoint(job.id)
            if FileManager.default.fileExists(atPath:folder.path) { try? FileManager.default.removeItem(at:folder) }
        }
        queue.changed = { [weak self] in self?.objectWillChange.send() }
        queue.onFailure = { [weak self] job in
            let message = "\(job.kind.rawValue) · \(job.status) · \(job.failure ?? "")"
            Journal.write("\(job.paperID.prefix(8)) \(message)")
            if self?.current == job.paperID { self?.showNotice(job.kind.rawValue+"失败",action:.tasks,details:message) }
        }
        for view in [sourceView, second] {
            view.citationReader = self
            view.delegate = view.linkDelegate
            view.highlights.history=annotationHistory
            view.highlights.install(view)
            view.highlights.didMigrate = { [weak self] in self?.refreshMarks($0) }
            view.highlights.didSave = { [weak self] id, translated, uuid, entry in
                guard let self, let item = self.papers.first(where: { $0.id == id }) else { return }
                self.marks.update(item, translated:translated, id:uuid, entry:entry)
                if self.marks.hasMarks(id) { self.contentFlags[id,default:[]].insert(.annotated) }
                else { self.contentFlags[id]?.remove(.annotated) }
            }
            view.highlights.failure = { [weak self] in self?.error=$0 }
            view.activate = { [weak self,weak view] in if let view {self?.activate(view)} }
            view.zoomEnded = { [weak self,weak view] in
                guard let self,let view,view.bounds.width>40,
                      let page=view.currentPage else {return}
                self.setZoom(self.relativeScale(view,page))
            }
            view.highlights.notice = { [weak self] text in self?.showNotice(text) }
            view.highlights.askEntry = { [weak self,weak view] entry in
                guard let self,let view else {return}
                self.askAnnotation(AnnotationRow(entry:entry,translated:view===self.second))
            }
            view.displayMode = .singlePageContinuous
            view.displayDirection = .vertical
            view.backgroundColor = .windowBackgroundColor
            view.autoScales = false
        }
        // Never treat unreadable metadata as an empty library or prune its pending jobs.
        do {
            let list = try Self.readCatalog(Self.indexFile, empty: [Paper]())
            guard Set(list.map(\.id)).count == list.count,
                  list.allSatisfy({ $0.pages > 0 && !$0.id.isEmpty && !$0.id.contains("/") && $0.id != "." && $0.id != ".." }) else {
                throw ReaderError("论文索引包含无效或重复记录，已保留文件并暂停写入。请从备份恢复索引。")
            }
            let groups = try Self.readCatalog(Self.groupsFile, empty: Organizer())
            organizer = groups
            let validIDs = Set(list.map(\.id))
            var seen = Set<String>()
            organizer.later = groups.later?.filter { validIDs.contains($0) && seen.insert($0).inserted }
            var catalog=[String:PaperSummary]()
            papers=list.map { item in
                let record=try? MetadataStore.load(item)
                let entry=item.displaying(record)
                catalog[item.id]=PaperSummary(entry,record)
                return entry
            }
            for item in papers { refreshMarks(item) }
            summaries=catalog
            browser.restore(Set(catalog.keys))
            indexedIDs=Set(list.filter{$0.indexed}.map{$0.id})
            metadataObserver=NotificationCenter.default.addObserver(forName:MetadataStore.changed,object:nil,queue:.main) { [weak self] event in
                guard let item=event.object as? Paper else {return}
                Task { @MainActor in
                    self?.refreshSummary(item,record:try? MetadataStore.load(item))
                }
            }
        } catch {
            libraryBlocked = true
            self.error = error.localizedDescription
            return
        }
        let last = UserDefaults.standard.string(forKey: "reading.last")
        if case let .reading(id) = LibrarySelection.resolve(last,papers:papers) {
            select(id,recordVisit:false)
        } else {
            clearSelection()
        }
        do { try queue.restore { self.recoveryWork($0) } }
        catch { self.error = "无法恢复队列 · " + error.localizedDescription }
    }

    private static func readCatalog<T:Decodable>(_ url:URL, empty:T) throws -> T {
        do { return try JSONDecoder().decode(T.self,from:Data(contentsOf:url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return empty }
        catch { throw ReaderError("无法读取论文库中的 \(url.lastPathComponent)。已暂停导入和分组修改。请检查文件权限或从备份恢复后重新打开应用。") }
    }

    func canEditLibrary() -> Bool {
        if libraryBlocked { error = "论文库暂不可写。请检查权限或从备份恢复后重新打开应用。" }
        return !libraryBlocked
    }

    @Published var trail = ReadingHistory()
    private var pendingSave: Task<Void, Never>?
    var place: ReadingPlace? {
        guard let current, paper != nil else { return nil }
        return ReadingPlace(id:current, page:page, fraction:anchor.fraction, zoom:zoom,
                            mode:mode, expanded:notesExpanded, quick:quickSelected, synced:synced, other:otherPosition,rightActive:dual && rightActive,
                            section:readingSection,sectionFraction:sectionFraction,briefPosition:briefPosition,deepPosition:deepPosition,zoomByMode:zoomByMode,twoPages:twoPages,fitPage:fitPage,preferredWholePage:preferredWholePage)
    }
    func remember(delayed: Bool = false) {
        pendingSave?.cancel()
        guard delayed else { place?.save(); return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !Task.isCancelled { self?.place?.save() }
        }
    }
    func markLocation() {
        if case .back = notice?.action { notice=nil }
        if let place { trail.record(place) }
    }
    func navigate(forward: Bool) {
        guard let place else { return }
        if case .back = notice?.action { notice=nil }
        let prior = trail
        guard let next = trail.step(forward:forward, from:place) else { return }
        restore(next)
        if current != next.id { trail = prior }
    }
    func restore(_ saved: ReadingPlace) {
        guard let item = papers.first(where: { $0.id == saved.id }) else { return }
        if current != saved.id { select(saved.id, fromChat:true, preserveScope:scope == "annotations") }
        guard current == saved.id else { return }
        let restored = saved.valid(pages:item.pages, translated:canSwitchLanguage)
        switchPDF(restored.mode)
        twoPages=restored.twoPages ?? false
        preferredWholePage=restored.preferredWholePage
        fitPage=restored.fitPage ?? false
        zoomByMode=restored.zoomByMode
        zoom = restored.zoom
        notesExpanded = restored.expanded
        if restored.quick != quickSelected && !(restored.quick ? briefNotes : deepNotes).isEmpty {
            quickSelected = restored.quick
            notes = quickSelected ? briefNotes : deepNotes
        }
        rightActive=dual && restored.rightActive
        synced=restored.synced
        otherPosition=restored.other
        restoreSection(restored)
        go(restored.page, fraction:restored.fraction, record:false)
        scheduleLayout()
    }
    func nudgeZoom(_ factor:CGFloat) {
        let current=activePDF.currentPage.map{relativeScale(activePDF,$0)} ?? zoom
        setZoom(current*factor)
    }
    func setZoom(_ scale: CGFloat,whole:Bool=false) {
        fitPage=whole
        zoom = min(5,max(0.4,scale))
        layoutPDFs()
        remember()
    }
    func clearSelection() {
        // Save the paper's position independently of the selection restored at launch.
        remember()
        UserDefaults.standard.removeObject(forKey:"reading.last")
        moving = true
        defer { moving = false }
        readingSection=0
        sectionFraction=0
        synced=true
        otherPosition=nil
        notice=nil
        find.close(); find.query=""
        rightActive=false
        current = nil
        finishDrawing([sourceView,second])
        for view in [sourceView,second] {
            if let token = clips.removeValue(forKey:ObjectIdentifier(view)) {
                NotificationCenter.default.removeObserver(token)
            }
            view.highlightedSelections = nil
            view.highlights.detach()
            view.document = nil
        }
        original = nil
        documents.removeAllObjects()
        translationMap = nil
        briefNotes = []
        deepNotes = []
        notes = []
        quickSelected = false
        sourceChinese = false
        available = false
        mode = .original
        page = 0
        anchor = (0,0)
        zoom = 1
        zoomByMode=nil
        chat.useLibraryIfIdle()
    }

    func select(_ id: String,fromChat:Bool=false,preserveScope:Bool=false,recordVisit:Bool=true) {
        if id == current { returnToLibrary(); return }
        guard let target = papers.first(where:{$0.id == id}), flushAnnotations() else { return }
        guard
              let document = openPDF(target.original), !document.isLocked, document.pageCount == target.pages else {
            error = "无法打开论文库中的 PDF。请重新导入相同的原始文件以修复副本。"
            return
        }
        returnToLibrary()
        if !preserveScope && !matches(id,scope) {changeScope("all")}
        if recordVisit {browser.visit(id,freeze:scope=="recent" || browser.order == .recent)}
        if !fromChat { markLocation() }
        remember()
        moving = true
        if chat.reading?.document != id { chat.reading=nil }
        if !fromChat && !chat.busy && chat.draft.isEmpty && chat.keywords.isEmpty && chat.focus == nil
            && (!asking || (chat.thread.turns.isEmpty && chat.thread.range == .current)) {
            chat.open(id)
        }
        readingSection=0
        notice=nil
        find.close(); find.query=""
        finishDrawing([sourceView,second])
        current = id
        if organizer.unread?.contains(id) == true { organize { $0.unread?.remove(id) } }
        guard let paper else { return }
        func edition(_ file:URL, quick:Bool) -> [Note] {
            guard FileManager.default.fileExists(atPath:file.path) else {return []}
            do {return try Note.read(file,pages:paper.pages,quick:quick)}
            catch {
                showNotice("部分解读无法读取，已保留文件。请检查备份或重新生成。")
                return []
            }
        }
        briefNotes = edition(paper.brief,quick:true)
        deepNotes = edition(paper.notes,quick:false)
        let stored = ReadingPlace.load(id)
        quickSelected = !briefNotes.isEmpty && (stored.quick || deepNotes.isEmpty)
        notesExpanded = stored.expanded
        notes = quickSelected ? briefNotes:deepNotes
        translationMap=nil
        original = document
        sourceChinese = Self.isChinese(original)
        let translated = paper.translated ? openPDF(paper.translation) : nil
        available = translated?.pageCount == paper.pages
        let saved = stored.valid(pages:paper.pages, translated:canSwitchLanguage)
        synced=saved.synced
        otherPosition=saved.other
        restoreSection(saved)
        page = saved.page
        anchor = (page,saved.fraction)
        mode = saved.mode
        rightActive=dual && saved.rightActive
        sourceView.highlightedSelections = nil
        second.highlightedSelections = nil
        sourceView.highlights.detach()
        second.highlights.detach()
        sourceView.document = original
        sourceView.highlights.attach(paper,translated:false)
        second.document = mode == .original ? nil : translated
        if second.document != nil {second.highlights.attach(paper,translated:true)}
        if mode != .original { translationMap = paper.verifiedMap() }
        twoPages=saved.twoPages ?? false
        preferredWholePage=saved.preferredWholePage
        fitPage=saved.fitPage ?? false
        zoomByMode=saved.zoomByMode
        zoom = saved.zoom
        scheduleLayout()
        moving = false
        remember()
    }
    private static func isChinese(_ doc: PDFDocument?) -> Bool {
        guard let doc, doc.pageCount > 0 else { return false }
        let detector = NLLanguageRecognizer()
        // Sample the body too, since a cover or abstract may be bilingual.
        let pages = Set([0,1,2,doc.pageCount/3,doc.pageCount/2,doc.pageCount*2/3])
        for i in pages.sorted() where i < doc.pageCount {
            if let text = doc.page(at:i)?.string {
                detector.processString(String(text.prefix(2600)))
            }
        }
        let language = detector.dominantLanguage
        return language == .simplifiedChinese || language == .traditionalChinese
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { add(panel.urls, to: scope) }
    }
    func add(_ url: URL) { add([url], to: scope) }

    func importDrop(_ urls:[URL],to destination:String,openSingle:Bool=false)->Bool {
        let files=PaperImport.pdfs(urls)
        guard !files.isEmpty else {
            showNotice("请拖入 PDF 文件",details:"仅支持本地 PDF 文件。")
            return false
        }
        add(files,to:destination,openSingle:openSingle,skipped:urls.count-files.count)
        return true
    }

    func importDiscovery(_ url: URL, paper: ArxivPaper, group: String, confirmed: String?, saveForLater: Bool = false) async throws {
        while let pending = importTask { await pending.value }
        guard !transferring, canEditLibrary() else { throw ReaderError("论文库暂不可写，请稍后重试。") }
        guard group == "all" || group == "later" || organizer.groups.contains(where: { $0.id == group }) else {
            throw ReaderError("目标分组已移除，请重新选择。")
        }
        if let existing = match(paper) {
            if existing.exact {
                if group != "all" || saveForLater { include(existing.paper.id, in: group,saveForLater:saveForLater) }
                return
            }
            guard existing.paper.id == confirmed else { throw ReaderError("论文库中出现相似论文，请核对后重试。") }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
            add([url], to: group, openSingle: false, publication: paper, saveForLater:saveForLater) { continuation.resume(with: $0) }
        }
    }

    func add(_ urls:[URL],to destination:String,openSingle:Bool=true,skipped:Int=0,
             publication: ArxivPaper? = nil, saveForLater: Bool = false, completion: ((Result<Void,Error>) -> Void)? = nil) {
        guard !transferring, canEditLibrary(), !urls.isEmpty else {
            completion?(.failure(ReaderError("论文库暂不可写。")))
            return
        }
        let previous=importTask
        let initial=current
        let initialScope=scope
        let initialSearch=search
        let initialFilters=filters
        let initialDiscovery=discovering
        let ticket=UUID()
        lastImport=ticket
        if previous==nil {importProgress="准备导入"}
        importTask=Task { [weak self] in
            await previous?.value
            guard let self else { completion?(.failure(CancellationError())); return }
            defer {
                if self.lastImport==ticket {self.importTask=nil;self.importProgress=nil}
            }
            var failures=[String](),incoming=[Paper]()
            for (index,url) in urls.enumerated() {
                self.importProgress="正在导入 \(index+1)/\(urls.count)"
                do {
                    let item=try await Task.detached(priority:.userInitiated) {
                        try Library.importPDF(url, publication: publication)
                    }.value
                    incoming.append(item)
                } catch { failures.append(url.lastPathComponent+" · "+error.localizedDescription) }
            }
            // Merge against the latest library so concurrent edits and renames survive.
            var batch=PaperImport(papers:self.papers,organizer:self.organizer,destination:destination,saveForLater:saveForLater)
            for item in incoming {
                if FileManager.default.fileExists(atPath:item.original.path) {batch.insert(item)}
                else {failures.append(item.title+" · 文件已移除")}
            }
            var summary=[String]()
            let group=PaperImport.label(destination,in:self.organizer)
            var action:ReaderNotice.Action?
            do {
                if batch.added>0 {
                    try Library.save(batch.papers,to:Self.indexFile)
                    let oldIDs=Set(self.papers.map(\.id))
                    self.papers=batch.papers
                    if destination != "knowledge" && UserDefaults.standard.bool(forKey:"chat.auto") {
                        for p in self.papers where !oldIDs.contains(p.id) && !p.indexed {self.enqueueIndexIfNeeded(p,automatic:true)}
                    }
                }
                for item in incoming {
                    self.refreshMarks(item)
                    self.refreshSummary(item,record:try? MetadataStore.load(item))
                    if item.indexed {self.indexedIDs.insert(item.id)}
                }
                if batch.updatedGroups {
                    try Library.save(batch.organizer,to:Self.groupsFile)
                    self.organizer=batch.organizer
                }
                if let id=batch.selected {
                    summary.append(group)
                    if saveForLater && destination != "later" {summary.append("已加入稍后阅读")}
                    if destination == "knowledge" {
                        let ids = Set(incoming.map(\.id))
                        let candidates = self.papers.filter { ids.contains($0.id) && !$0.indexed }
                        var queued = 0
                        for paper in candidates {
                            if self.enqueueIndexIfNeeded(paper) { queued += 1 }
                        }
                        if queued == 0 && !candidates.isEmpty {
                            summary.append(self.modelSettingsPage == nil ? "论文正在处理" : "请先配置向量模型，再加入知识库")
                        }
                        if queued > 0 { summary.append("正在建立索引 \(queued) 篇") }
                        if candidates.isEmpty { summary.append("已建立索引") }
                    }
                    if batch.added>0 {summary.append("新增 \(batch.added) 篇")}
                    if batch.reused>0 {summary.append("已在库中 \(batch.reused) 篇")}
                    let unchanged=self.current==initial && self.scope==initialScope && self.search==initialSearch
                        && self.filters==initialFilters && self.discovering==initialDiscovery
                    if !saveForLater && destination != "later" && publication == nil && unchanged && (initial==nil || (openSingle && urls.count==1)) {
                        self.changeScope((destination == "knowledge" && self.activeStudy(id) != nil) || self.matches(id,destination) ? destination:"all")
                        self.select(id,recordVisit:false)
                    } else if incoming.count==1 && self.current != id {
                        action = .paper(id)
                    }
                }
            } catch {failures.append(error.localizedDescription)}
            if publication != nil, destination != "all", destination != "later", !self.organizer.groups.contains(where: { $0.id == destination }) {
                failures.append("目标分组已移除，论文已保留在全部论文。")
            }
            if let failure = failures.first { completion?(.failure(ReaderError(failure))) }
            else { completion?(.success(())) }
            if skipped>0 {summary.append("已跳过 \(skipped) 项")}
            if !failures.isEmpty {summary.append("导入失败 \(failures.count) 项")}
            self.showNotice(summary.joined(separator:" · "),action:action,details:failures.joined(separator:"\n"))
        }
    }

    func showNotice(_ message:String,action:ReaderNotice.Action?=nil,details:String="") {
        noticeTimer?.cancel()
        notice=ReaderNotice(message:message,action:action,details:details)
        noticeTimer=Task { [weak self] in
            try? await Task.sleep(for:.seconds(details.isEmpty ? 4:8))
            if !Task.isCancelled {self?.notice=nil}
        }
    }

    func activateNotice(_ action:ReaderNotice.Action) {
        notice=nil
        switch action {
        case .paper(let id): select(id)
        case .article(let id,let quick):
            guard current==id else {return}
            if dual {switchPDF(.original)}
            selectArticle(quick)
        case .translation(let id):
            if current==id {switchPDF(.chinese)}
        case .tasks: showQueue=true
        case .reveal(let url): NSWorkspace.shared.activateFileViewerSelecting([url])
        case .back: navigate(forward:false)
        }
    }

    func translationReady(_ paper:Paper) {
        refreshMarks(paper)
        if chat.focus?.document==paper.id && chat.focus?.kind=="中文选区" {chat.focus=nil;chat.message="译文已更新，请重新选择要引用的段落"}
        guard current==paper.id else {return}
        translationRevision &+= 1
        if mode == .original {
            finishDrawing([second])
            second.highlights.detach()
            second.document=nil
            translationMap=nil
            available=openPDF(paper.translation)?.pageCount == paper.pages
        } else {
            switchPDF(mode,reload:true)
        }
        if available {showNotice("中文译文已完成",action:.translation(paper.id))}
    }

    func switchPDF(_ next: ReadingMode, reload: Bool = false) {
        guard let paper, next != mode || reload else { return }
        if !reload && next != .original && !canSwitchLanguage { return }
        guard reload || flushAnnotations() else {return}
        moving = true
        defer { moving = false }
        sourceView.highlights.closeEditor()
        second.highlights.closeEditor()
        sourceView.highlights.dismiss()
        second.highlights.dismiss()
        if reload || (next != .original && second.document == nil) {
            guard let translation = openPDF(paper.translation), translation.pageCount == paper.pages else {
                error = "无法打开译文。"
                return
            }
            if second.document !== translation {finishDrawing([second])}
            if second.document != nil {second.highlights.detach()}
            second.document = translation
            second.highlights.attach(paper,translated:true)
            translationMap=paper.verifiedMap()
        }
        // In independent comparison, keep the inactive pane's position when switching sides.
        if !synced && next != mode {
            if (next == .chinese) != chinese {
                let previous=PDFPosition(page:page,fraction:anchor.fraction)
                if let otherPosition { page=otherPosition.page; anchor=(page,otherPosition.fraction) }
                otherPosition=previous
            } else if otherPosition == nil {
                otherPosition=PDFPosition(page:page,fraction:anchor.fraction)
            }
        }
        if next == .comparison && mode != next {rightActive=chinese}
        if synced && dual && next != .comparison && (next == .chinese) != rightActive {
            anchor.fraction=mappedFraction(anchor.fraction,page:anchor.page,reverse:rightActive)
        }
        if next != .comparison {rightActive=false}
        let usingDefault = preferredWholePage == nil && (fitPage || abs(zoom-1)<0.001)
        if next != mode {
            if zoomByMode == nil { zoomByMode=[:] }
            zoomByMode?[mode.rawValue]=fitPage ? 0:zoom
            if let saved=zoomByMode?[next.rawValue] {
                fitPage=saved == 0
                zoom=fitPage ? 1:min(5,max(0.4,saved))
            } else if usingDefault {fitPage=twoPages && next != .comparison}
        }
        mode = next
        if find.visible {
            if !dual || !reload {find.scope=activePDF === second ? .chinese:.original}
            find.search(paper)
        } else {find.reset()}
        remember()
        scheduleLayout()
    }

    func showNotes(_ visible: Bool) {
        guard !dual && complete else { return }
        notesExpanded = visible
        remember()
        scheduleLayout()
    }

    func go(_ index: Int, fraction: CGFloat = 0, record: Bool = true) {
        guard let target = pdf.document?.page(at: index) else { return }
        moving = true
        defer { moving = false }
        if record { markLocation(); recordReading() }
        anchor = (index,min(1,max(0,fraction)))
        page = index
        remember()
        pdf.highlightedSelections = nil
        if pdf.documentView?.enclosingScrollView != nil { align(pdf) }
        else { pdf.go(to:target) }
        if dual && synced { align(second) }
    }
    private func confirmRepeat(_ operation:String, paper:Paper) -> Bool {
        return AppDialog.confirm("确定要重新\(operation)吗？",
            "重新处理全部 \(paper.pages) 页会再次调用模型，可能产生费用。成功后将替换原结果，失败时保留原结果。",
            subtitle:"《\(paper.title)》", action:"重新" + operation, destructive:false)
    }
    private func signature(_ kind:JobKind, settings:Preferences) -> String {
        var roles: [Purpose] = kind == .translation ? [.translating] : settings.vision ? [.reading,.vision] : [.reading]
        if kind == .translation && settings.vision { roles.append(.vision) }
        if kind != .translation && settings.ragMode != .off { roles.append(.embedding) }
        var identity = roles.flatMap { role -> [String] in
            let item = settings.spec(role)
            let address = settings.connections.first { $0.id == item.connection }?.address ?? ""
            return [item.connection.uuidString,address,item.model,settings.connection(item.connection)?.provider.rawValue ?? ""]
        }
        if kind != .translation { identity += ["study-0200-beta1",settings.parserMode.rawValue,settings.ragMode.rawValue,String(settings.reorders(quick:true)),String(settings.reorders(quick:false))] }
        return Data(SHA256.hash(data:Data(identity.joined(separator:"\0").utf8))).base64EncodedString()
    }

    private func recoveryWork(_ job:Job) -> JobQueue.Work? {
        guard let paper = papers.first(where:{ $0.id == job.paperID }) else { return nil }
        let settings = prefs
        return { [weak self] id in
            guard let self else { return }
            guard self.signature(job.kind,settings:settings) == job.signature else {
                throw ReaderError("模型、服务、解析模式或解读版本已变更。请恢复原设置后重试，旧版解读任务请重新生成。")
            }
            try await self.process(paper,kind:job.kind,id:id,settings:settings)
        }
    }

    func retry(_ job:Job) {
        guard job.kind == .translation || activeStudy(job.paperID)==nil, let work = recoveryWork(job) else { return }
        queue.retry(job.id,work:work)
    }

    private func submit(_ paper:Paper, kind:JobKind, restart:Bool) {
        if let failed = queue.jobs.first(where:{ $0.paperID == paper.id && $0.kind == kind && !$0.active }),
           failed.signature == signature(kind,settings:prefs), failed.restart == restart {
            retry(failed)
            return
        }
        let settings = prefs
        queue.enqueue(paper.id,kind:kind,restart:restart,signature:signature(kind,settings:settings)) { [weak self] id in
            try await self?.process(paper,kind:kind,id:id,settings:settings)
        }
    }

    func activeStudy(_ id:String?) -> Job? {
        queue.jobs.first { $0.paperID==id && $0.kind != .translation && $0.active }
    }
    func publish(_ result:[Note],quick:Bool,for paper:Paper) {
        guard current==paper.id else {return}
        let wasEmpty=notes.isEmpty
        if quick { briefNotes=result; briefPosition=nil }
        else { deepNotes=result; deepPosition=nil }
        if wasEmpty || quickSelected==quick {
            notes=result
            quickSelected=quick
            if wasEmpty { notesExpanded=false }
            readingSection=0;sectionFraction=0;readingRevision += 1
            remember()
        }
        showNotice((quick ? "速读":"精读")+"已完成",action:.article(paper.id,quick))
    }

    func selectArticle(_ quick:Bool,section:Int?=nil) {
        let selected=quick ? briefNotes:deepNotes
        guard !selected.isEmpty else { return }
        let saved = quick ? briefPosition : deepPosition
        let mapped = notes.indices.contains(readingSection)
            ? ReadingContext.destinations(notes[readingSection],in:selected).first : nil
        let destination = section ?? saved?.section ?? mapped ?? 0
        readingSection=selected.indices.contains(destination) ? destination:0
        sectionFraction=section == nil ? saved?.fraction ?? 0:0
        readingRevision += 1
        quickSelected=quick
        if section != nil {
            bookmark=ArticleBookmark(section:readingSection,folds:saved?.folds)
        }
        notes=selected
        notesExpanded=true
        remember()
        scheduleLayout()
    }
    @discardableResult
    func enqueueIndexIfNeeded(_ paper:Paper, automatic:Bool=false, refresh:Bool=false) -> Bool {
        guard activeStudy(paper.id) == nil, refresh || !paper.indexed else { return false }
        if !automatic && prefs.ragMode == .on && needsSetup(.embedding) { return false }
        submit(paper,kind:.knowledge,restart:refresh)
        return true
    }

    func knowledgeAction(_ paper:Paper,remove:Bool=false) {
        guard remove else {
            enqueueIndexIfNeeded(paper,refresh:paper.indexed)
            return
        }
        guard activeStudy(paper.id)==nil else { return }
        do {
            try FileManager.default.removeItem(at:paper.knowledge)
            indexedIDs.remove(paper.id)
        } catch { self.error=error.localizedDescription }
    }
    func confirmNewArticle(_ kind:JobKind) {
        guard activeStudy(current)==nil, (kind == .quick ? briefNotes:deepNotes).isEmpty else {return}
        if let paper, AppDialog.confirm("生成\(kind.rawValue)吗？","将向已配置的模型发送论文内容，可能产生费用。",subtitle:"《\(paper.title)》",action:"生成",destructive:false) {
            analyze(kind)
        }
    }
    func analyze(_ kind:JobKind) {
        guard kind == .quick || kind == .deep, activeStudy(current)==nil, let paper, original != nil else { return }
        guard !needsSetup(.reading),
              !prefs.vision || !needsSetup(.vision),
              prefs.ragMode != .on || !needsSetup(.embedding) else { return }
        let repeatJob=kind == .quick ? !briefNotes.isEmpty : !deepNotes.isEmpty
        if repeatJob && !confirmRepeat(kind.rawValue,paper:paper) { return }
        submit(paper,kind:kind,restart:repeatJob)
    }
    func translate() {
        guard canTranslate, let paper else { return }
        guard !needsSetup(.translating) else {return}
        if paper.translated && !confirmRepeat("翻译",paper:paper) { return }
        submit(paper,kind:.translation,restart:paper.translated)
    }

    private func process(_ paper:Paper,kind:JobKind,id:UUID,settings:Preferences) async throws {
        guard FileManager.default.fileExists(atPath:paper.original.path) else { throw ReaderError("原文文件缺失。") }
        defer { contentFlags[paper.id] = ContentFlag.read(paper, annotated:marks.hasMarks(paper.id)) }
        switch kind {
        case .quick,.deep,.knowledge:
            try await processStudy(paper,kind:kind,id:id,settings:settings)
        case .translation:
            let client = try settings.resolve(.translating)
            queue.report(id,"准备翻译组件")
            _ = try await Components.shared.require(.translate,paper:paper,reason:"翻译和中文排版将在独立环境中运行。")
            let qps = settings.qps
            let update: @Sendable (String) -> Void = { [weak self] stage in
                Journal.write("\(paper.id.prefix(8)) 翻译 · \(stage)")
                Task { @MainActor in self?.queue.report(id,stage) }
            }
            var scan = try await Scan.inspect(paper) { self.queue.report(id,"检查文字 \($0)/\(paper.pages)") }
            let needsOCR = scan.pages.contains { $0.text.isEmpty }
            let scanned = scan.pages.contains { $0.ocr?.isEmpty == false }
            let cached = FileManager.default.fileExists(atPath:paper.layoutCache.path)
            if needsOCR || (scanned && (settings.parserMode == .on || cached)) {
                scan.pages = try await preparePages(paper,id:id,settings:settings)
            }
            if settings.vision, scan.pages.contains(where: { $0.ocr?.isEmpty == false }),
               let vision = try? settings.resolve(.vision) {
                try await ScanMath.prepare(paper,scan:scan,client:vision,id:id,report:update)
            }
            let translationScan = scan
            let worker = Task.detached {
                try Translation.run(paper,scan:translationScan,client:client,qps:qps,id:id,report:update)
            }
            try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
                Task.detached { LocalEngine.stop(id) }
            }
            if self.current == paper.id {
                self.translationReady(paper)
            }
        }
    }
}

struct PDFPane: NSViewRepresentable {
    let reader: Reader
    var right = false
    func makeNSView(context: Context) -> PDFView { right ? reader.second : reader.sourceView }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView:PDFView, context:Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
    func updateNSView(_ view: PDFView, context: Context) {}
}


struct NotesPane: NSViewRepresentable {
    @ObservedObject var reader: Reader

    @MainActor final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var reader: Reader?
        var rendered: [Note] = []
        var document = ""
        var token = ""
        var counterpart:[Note]=[]
        var ready = false
        var revision = -1
        var fontSize=0
        // Limit the two rendered editions to the currently displayed PDF.
        private var markupCache=[Bool:(notes:[Note],html:String)]()
        private weak var source:PDFDocument?
        var studyBusy=false
        var translated = false
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            refresh(webView)
        }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let reader,reader.notesVisible,reader.current==document,reader.readingRevision==revision,reader.notes==rendered,
                  message.frameInfo.isMainFrame else {return}
            if message.name=="reading" {
                guard let data=message.body as? [String:Any],data["token"] as? String==token,
                      let index=data["section"] as? Int,rendered.indices.contains(index) else {return}
                switch data["action"] as? String {
                case "visible":
                    reader.recordSection(index,fraction:data["fraction"] as? Double ?? 0,
                                         folds:data["folds"] as? [Int],block:data["block"] as? Int,offset:data["offset"] as? Double)
                case "source":
                    if let part=data["part"] as? Int, let ref=data["ref"] as? Int,
                       let lang=data["lang"] as? Int, (1...3).contains(lang) {
                        reader.showEvidence(index,part:part,reference:ref,language:lang)
                    }
                case "selection":
                    if let text=data["text"] as? String {reader.askAbout(index,excerpt:text)}
                case "figure":
                    if let page=data["target"] as? Int, let paper=reader.paper, (0..<paper.pages).contains(page) {
                        reader.markLocation()
                        reader.switchPDF(.original)
                        reader.go(page,record:false)
                        reader.showNotice("第 \(page+1) 页",action:.back)
                    }
                case "ask": reader.askAbout(index)
                case "generateDeep":
                    if reader.quickSelected && reader.deepNotes.isEmpty {reader.confirmNewArticle(.deep)}
                case "jump":
                    let other=reader.quickSelected ? reader.deepNotes:reader.briefNotes
                    guard let target=data["target"] as? Int,
                          ReadingContext.destinations(rendered[index],in:other).contains(target) else {return}
                    reader.selectArticle(!reader.quickSelected,section:target)
                default: break
                }
                return
            }
            guard let data=message.body as? [Int],(3...4).contains(data.count),(1...3).contains(data[2]) else {return}
            reader.showEvidence(data[0],part:data[1],reference:data.count == 4 ? data[3] : 0,language:data[2])
        }
        func refresh(_ web: WKWebView) {
            guard ready, let reader, let paper = reader.paper else { return }
            if fontSize != reader.articleSize {
                fontSize=reader.articleSize
                web.callAsyncJavaScript("setArticleSize(size)",arguments:["size":fontSize],in:nil,in:.page,completionHandler:nil)
            }
            let other=reader.quickSelected ? reader.deepNotes:reader.briefNotes
            let busy=reader.activeStudy(reader.current) != nil
            if busy != studyBusy {
                studyBusy=busy
                web.callAsyncJavaScript("updateDeepAction(busy)",arguments:["busy":busy],in:nil,in:.page,completionHandler:nil)
            }
            let unchanged=document==paper.id && source === reader.original && rendered==reader.notes
            let sameArticle=unchanged && revision==reader.readingRevision
            let sameLanguage=translated==reader.canSwitchLanguage
            guard !sameArticle || !sameLanguage || counterpart != other else {return}
            if document != paper.id || source !== reader.original {
                markupCache.removeAll()
                source=reader.original
            }
            revision=reader.readingRevision
            counterpart=other
            token=UUID().uuidString
            translated = reader.canSwitchLanguage
            rendered = reader.notes
            document = paper.id
            let routes=rendered.map { note in
                ReadingContext.destinations(note,in:other).map { ["index":$0,"title":other[$0].chapter] as [String:Any] }
            }
            var config:[String:Any]=["token":token,"quick":reader.quickSelected,"routes":routes,
                                     "offerDeep":reader.quickSelected && other.isEmpty,"busy":busy]
            config["fraction"]=reader.sectionFraction
            config["section"]=reader.readingSection
            config["translated"]=translated
            config["folds"]=reader.bookmark?.folds
            config["block"]=reader.bookmark?.block
            config["offset"]=reader.bookmark?.offset
            if sameArticle {
                web.callAsyncJavaScript("updateReadingActions(config)",arguments:["config":config],in:nil,in:.page,completionHandler:nil)
                return
            }
            if unchanged {
                web.callAsyncJavaScript("updateReadingActions(config);restoreBookmark(config)",arguments:["config":config],in:nil,in:.page,completionHandler:nil)
                return
            }
            let markup:String
            if let cached=markupCache[reader.quickSelected],cached.notes==reader.notes {
                markup=cached.html
            } else {
                markup=ArticleHTML.markup(reader.notes,paper:paper,document:reader.original,translated:true)
                if markup.utf8.count < 24*1024*1024 { markupCache[reader.quickSelected]=(reader.notes,markup) }
            }
            let page=rendered.indices.contains(reader.readingSection) ? reader.readingSection:0
            let args:[String:Any]=["html":markup,"id":paper.id+(reader.quickSelected ? "-q":"-d"),"page":page,"config":config]
            web.callAsyncJavaScript("render(html,id,page,config)",arguments:args,in:nil,in:.page,completionHandler:nil)
        }

    }
    func makeCoordinator() -> Bridge { Bridge() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let bridge = context.coordinator
        bridge.reader = reader
        config.userContentController.add(bridge, name: "position")
        config.userContentController.add(bridge,name:"reading")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = bridge
        if let url = Bundle.main.url(forResource: "reader", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: url)
        }
        return web
    }
    func updateNSView(_ web: WKWebView, context: Context) { context.coordinator.refresh(web) }
}
