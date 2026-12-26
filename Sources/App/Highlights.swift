import PDFKit
import AppKit

enum HighlightColor:Int, Codable, CaseIterable {
    case yellow, green, blue, pink
    var name:String { ["黄色","绿色","蓝色","粉色"][rawValue] }
    var ink:NSColor {
        switch self {
        case .yellow: return NSColor(srgbRed:1,green:0.86,blue:0.24,alpha:1)
        case .green: return NSColor(srgbRed:0.38,green:0.87,blue:0.57,alpha:1)
        case .blue: return NSColor(srgbRed:0.43,green:0.74,blue:1,alpha:1)
        case .pink: return NSColor(srgbRed:1,green:0.56,blue:0.73,alpha:1)
        }
    }
}

struct TextHighlight:Codable, Equatable {
    struct Line:Codable, Equatable {
        let page:Int
        let rect:CGRect
    }
    var modified: Date?
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.note == rhs.note && lhs.text == rhs.text &&
        lhs.lines == rhs.lines && lhs.color == rhs.color
    }
    var id=UUID()
    var note:String?
    let text:String
    let lines:[Line]
    var color:HighlightColor

    init?(_ selection:PDFSelection, in document:PDFDocument) {
        guard let value=selection.string,!value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              selection.pages.allSatisfy({$0.document === document}) else {return nil}
        var parts=[Line]()
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let box=line.bounds(for:page).intersection(page.bounds(for:.mediaBox))
                if !box.isEmpty {parts.append(Line(page:document.index(for:page),rect:box))}
            }
        }
        guard !parts.isEmpty else {return nil}
        text=value
        lines=parts
        color = .yellow
    }
}

// Only these transient PDFKit objects belong to us. Never remove imported annotations.
private final class ReaderInk:PDFAnnotation {}

@MainActor final class HighlightController:NSObject {
    private weak var view:AskPDFView?
    private(set) var file:URL?
    var notice:((String)->Void)?
    var askEntry:((TextHighlight)->Void)?
    func stage(_ id:UUID,text:String) {
        guard let file,let entry=records.first(where:{$0.id==id}) else {return}
        do {try Library.save(AnnotationStore.Draft(id:id,before:entry.note,text:text),to:AnnotationStore.draft(file))}
        catch {notice?("备注草稿暂未保存")}
    }
    func clearDraft() {
        if let file {try? FileManager.default.removeItem(at:AnnotationStore.draft(file))}
    }
    // PDFKit records annotation additions and removals for the document's lifetime.
    // Keep unchanged marks in cached documents, without retaining pages or documents.
    private final class MarkSet {
        private final class Reference {
            weak var value:ReaderInk?
            init(_ value:ReaderInk) { self.value=value }
        }
        private let entries:[UUID:[Reference]]
        init(_ ink:[UUID:[ReaderInk]]) { entries=ink.mapValues { $0.map(Reference.init) } }
        var live:[UUID:[ReaderInk]] { entries.mapValues { $0.compactMap { $0.value } } }
    }
    private let cached=NSMapTable<PDFDocument,MarkSet>.weakToStrongObjects()
    private var ink=[UUID:[ReaderInk]]()
    private(set) var records=[TextHighlight]()
    weak var history:AnnotationHistory?
    private var popup:NSPopover?
    var editor:AnnotationEditor? {popup?.contentViewController as? AnnotationEditor}
    private var translated=false
    private var pending:TextHighlight?
    private(set) var toolbar:NSView?
    private var monitor:Any?
    private var tracking=false
    private var start=CGPoint.zero
    private var generation=0
    var failure:((String)->Void)?

    deinit { if let monitor {NSEvent.removeMonitor(monitor)} }

    func install(_ view:AskPDFView) {
        self.view=view
        NotificationCenter.default.addObserver(self,selector:#selector(closeEditor),name:NSApplication.willTerminateNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(selectionChanged),
            name:.PDFViewSelectionChanged,object:view)
        NotificationCenter.default.addObserver(self,selector:#selector(dismiss),
            name:.PDFViewScaleChanged,object:view)
    }

    func detach() {
        closeEditor()
        history?.reset()
        dismiss()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor=nil }
        if let doc=view?.document, !ink.isEmpty {
            cached.setObject(MarkSet(ink),forKey:doc)
        }
        ink.removeAll()
        file=nil
        records=[]
    }

    func attach(_ paper:Paper, translated:Bool) {
        guard let view,let doc=view.document else {return}
        if file != nil { detach() }
        self.translated=translated
        ink=cached.object(forKey:doc)?.live ?? [:]
        cached.removeObject(forKey:doc)
        do {
            let url=try AnnotationStore.location(paper,translated:translated)
            let migrate = translated && !FileManager.default.fileExists(atPath:url.path)
            records=try AnnotationStore.load(url,document:doc,translated:translated){notice?($0)}
            let ids=Set(records.map(\.id))
            for id in Array(ink.keys) where !ids.contains(id) { erase(id) }
            for entry in records {
                if let marks=ink[entry.id], marks.count==entry.lines.count,
                   zip(marks,entry.lines).allSatisfy({ mark,line in
                       mark.page === doc.page(at:line.page) && mark.bounds == line.rect
                   }) {
                    update(entry)
                } else {
                    erase(entry.id)
                    paint(entry,in:doc)
                }
            }
            file=url
            if migrate && !records.isEmpty { didMigrate?(paper) }
            monitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseUp,.scrollWheel,.keyDown]) { [weak self] event in
                guard let self else {return event}
                return self.handle(event)
            }
        } catch {
            for id in Array(ink.keys) { erase(id) }
            failure?("无法读取高亮，已保留原文件。")
        }
    }

    private func paint(_ entry:TextHighlight,in doc:PDFDocument) {
        for line in entry.lines {
            guard let page=doc.page(at:line.page) else {continue}
            let mark=ReaderInk(bounds:line.rect,forType:.highlight,withProperties:nil)
            mark.color=entry.color.ink.withAlphaComponent(0.62)
            mark.shouldPrint=false
            mark.contents=entry.note
            page.addAnnotation(mark)
            ink[entry.id,default:[]].append(mark)
        }
    }
    private func update(_ entry:TextHighlight) {
        let color=entry.color.ink.withAlphaComponent(0.62)
        for mark in ink[entry.id] ?? [] {
            if mark.color != color { mark.color=color }
            if mark.contents != entry.note { mark.contents=entry.note }
        }
    }
    private func erase(_ id:UUID) {
        for mark in ink.removeValue(forKey:id) ?? [] {mark.page?.removeAnnotation(mark)}
    }

    @discardableResult
    func replace(_ id:UUID,with entry:TextHighlight?,register:Bool=true,session:UUID?=nil)->Bool {
        guard let file,let doc=view?.document else {return false}
        let prior=records.first{$0.id==id}
        if prior==entry {return true}
        var next=records.filter{$0.id != id}
        var entry = entry
        if entry != nil { entry?.modified = Date() }
        if let entry {next.append(entry)}
        do {try AnnotationStore.save(next,to:file)}
        catch {failure?("批注未保存，请检查存储空间和目录权限。");return false}
        records=next
        didSave?(file.deletingLastPathComponent().lastPathComponent, translated, id, entry)
        if prior?.lines != entry?.lines {
            erase(id)
            if let entry {paint(entry,in:doc)}
        }
        if let entry {update(entry)}
        if register {history?.record(self,before:prior,after:entry,session:session)}
        return true
    }

    var didMigrate: ((Paper) -> Void)?
    var didSave: ((String, Bool, UUID, TextHighlight?) -> Void)?

    func editExisting(_ entry: TextHighlight) {
        present(entry)
        if pending?.id == entry.id { editNote() }
    }

    func commit(_ color:HighlightColor?) {
        guard var entry=pending else {return}
        if let color {entry.color=color}
        guard replace(entry.id,with:color==nil ? nil:entry) else {return}
        if let color {UserDefaults.standard.set(color.rawValue,forKey:"reading.highlightColor")}
        dismiss()
        view?.clearSelection()
    }

    func editorDidClose(_ editor:AnnotationEditor) {
        if self.editor===editor {popup=nil}
    }

    @objc func closeEditor() {
        guard let popup else {return}
        editor?.input.unmarkText()
        editor?.flush()
        popup.close()
        self.popup=nil
    }

    @objc func editNote() {
        guard var entry=pending,let view,let toolbar else {return}
        let rect=toolbar.frame
        closeEditor()
        if ink[entry.id]==nil {
            entry.color=HighlightColor(rawValue:UserDefaults.standard.integer(forKey:"reading.highlightColor")) ?? .yellow
            guard replace(entry.id,with:entry) else {return}
        }
        dismiss()
        view.clearSelection()
        let pop=NSPopover()
        popup=pop
        let editor=AnnotationEditor(entry,owner:self,translated:translated)
        editor.show(pop,at:rect,in:view)
    }

    func flash(_ entry:TextHighlight) {
        guard let view,let page=view.document?.page(at:entry.lines[0].page) else {return}
        let rect=entry.lines[0].rect
        let location=view.convert(rect,from:page)
        if !view.bounds.contains(location),let scroll=view.documentView?.enclosingScrollView {
            let clip=scroll.contentView
            let target=clip.convert(location,from:view)
            var viewport=clip.bounds
            if target.minX<viewport.minX || target.maxX>viewport.maxX {
                viewport.origin.x=target.minX-max(12,(viewport.width-target.width)/2)
            }
            if target.maxY<viewport.minY || target.minY>viewport.maxY {
                viewport.origin.y=target.midY-viewport.height/2
            }
            clip.scroll(to:clip.constrainBoundsRect(viewport).origin)
            scroll.reflectScrolledClipView(clip)
        }
        for mark in ink[entry.id] ?? [] {
            mark.color=entry.color.ink
            DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { [weak mark] in
                guard mark?.color == entry.color.ink else {return}
                mark?.color=entry.color.ink.withAlphaComponent(0.62)
            }
        }
    }

    @objc func dismiss() {
        generation &+= 1
        tracking=false
        toolbar?.removeFromSuperview()
        toolbar=nil
        pending=nil
    }

    private func handle(_ event:NSEvent)->NSEvent? {
        guard let view, view.citationReader?.discovering != true else {return event}
        if event.type == .keyDown {
            if event.window !== view.window || event.window?.firstResponder is NSTextView {return event}
            if let history,view.window != nil,!view.isHiddenOrHasHiddenAncestor,
               event.charactersIgnoringModifiers?.lowercased()=="z" {
                let flags=event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if flags == [.command] && history.canUndo {history.step(redo:false);return nil}
                if flags == [.command,.shift] && history.canRedo {history.step(redo:true);return nil}
            }
            if toolbar != nil, event.window === view.window, event.charactersIgnoringModifiers?.lowercased()=="h",
               event.modifierFlags.intersection(.deviceIndependentFlagsMask)==[.command,.shift] {
                commit(HighlightColor(rawValue:UserDefaults.standard.integer(forKey:"reading.highlightColor")) ?? .yellow)
                return nil
            }
            if toolbar != nil && event.keyCode==53 {dismiss();return nil}
            return event
        }
        if event.type == .leftMouseUp {
            if tracking {schedule()}
            return event
        }
        guard event.type == .leftMouseDown,!event.modifierFlags.contains(.control),event.window === view.window,view.window != nil,
              !view.isHiddenOrHasHiddenAncestor else {dismiss();return event}
        let point=view.convert(event.locationInWindow,from:nil)
        if toolbar?.frame.contains(point)==true {return event}
        dismiss()
        guard let hit=event.window?.contentView?.hitTest(event.locationInWindow),
              hit===view || hit.isDescendant(of:view) else {return event}
        start=point
        tracking=true
        schedule()
        return event
    }

    func didScroll() {if toolbar != nil {dismiss()}}

    @objc private func selectionChanged() {
        if tracking {schedule()}
        else if toolbar != nil {dismiss()}
    }
    private func schedule() {
        generation &+= 1
        let token=generation
        Task { @MainActor [weak self] in
            while NSEvent.pressedMouseButtons & 1 != 0 {
                guard self?.generation==token else {return}
                try? await Task.sleep(for:.milliseconds(12))
            }
            await Task.yield()
            guard let self,self.generation==token else {return}
            self.tracking=false
            if self.view?.currentSelection?.string?.isEmpty == false {self.presentSelection()}
            else {self.presentExisting(at:self.start)}
        }
    }

    func presentSelection() {
        guard let view,let doc=view.document,let selection=view.currentSelection,
              let new=TextHighlight(selection,in:doc) else {return}
        present(records.first{$0.lines==new.lines && $0.text==new.text} ?? new)
    }

    func presentExisting(at point:CGPoint) {
        guard let view,let page=view.page(for:point,nearest:false),let doc=view.document else {return}
        let pdfPoint=view.convert(point,to:page),index=doc.index(for:page)
        if let entry=records.last(where:{$0.lines.contains{$0.page==index && $0.rect.contains(pdfPoint)}}) {
            present(entry)
        }
    }

    private func present(_ entry:TextHighlight) {
        guard let view,let doc=view.document,file != nil else {return}
        let visible=entry.lines.compactMap { line -> CGRect? in
            guard let page=doc.page(at:line.page) else {return nil}
            let rect=view.convert(line.rect,from:page).intersection(view.visibleRect.intersection(view.bounds))
            return rect.isEmpty ? nil:rect
        }
        guard let first=visible.first else {return}
        dismiss()
        pending=entry
        let existing=ink[entry.id] != nil
        let panel = NSView()
        panel.wantsLayer = true
        var buttons=[NSView]()
        for color in HighlightColor.allCases {
            let image=NSImage(size:NSSize(width:24,height:24),flipped:false) { rect in
                color.ink.setFill()
                NSBezierPath(ovalIn:rect.insetBy(dx:2,dy:2)).fill()
                if existing && entry.color==color {
                    NSColor.black.withAlphaComponent(0.72).setStroke()
                    let check=NSBezierPath()
                    check.lineWidth=1.7
                    check.move(to:CGPoint(x:7,y:12))
                    check.line(to:CGPoint(x:11,y:8))
                    check.line(to:CGPoint(x:17,y:16))
                    check.stroke()
                }
                return true
            }
            let button=NSButton(image:image,target:self,action:#selector(apply(_:)))
            button.tag=color.rawValue
            button.toolTip=color.name+"高亮"
            buttons.append(button)
        }
        if existing || view.currentSelection != nil {
            let separator=NSBox(frame:NSRect(x:0,y:9,width:1,height:18))
            separator.boxType = .separator
            buttons.append(separator)
            let note = symbol(entry.note == nil ? "note.text.badge.plus" : "square.and.pencil",
                              entry.note == nil ? "添加备注" : "编辑备注", #selector(editNote))
            note.symbolConfiguration = .init(pointSize:15,weight:.regular)
            if entry.note != nil { note.contentTintColor = .controlAccentColor }
            buttons.append(note)
            buttons.append(symbol("bubble.left","询问 SideChat",#selector(ask)))
            if existing {buttons.append(symbol("trash","移除高亮",#selector(remove)))}
        }
        var x:CGFloat=5
        for item in buttons {
            if let button=item as? NSButton {
                button.isBordered=false
                button.setAccessibilityLabel(button.toolTip)
                button.frame=CGRect(x:x,y:3,width:30,height:30)
                x+=30
            } else {item.frame.origin.x=x+4;x+=9}
            panel.addSubview(item)
        }
        let width=x+5,area=view.visibleRect.intersection(view.bounds).insetBy(dx:5,dy:5)
        let bounds=visible.reduce(first){$0.union($1)}
        let above=view.isFlipped ? bounds.minY-44:bounds.maxY+8
        let below=view.isFlipped ? bounds.maxY+8:bounds.minY-44
        let y=above>=area.minY && above+36<=area.maxY ? above:below
        panel.frame=CGRect(x:max(area.minX,min(bounds.midX-width/2,area.maxX-width)),
                           y:max(area.minY,min(y,area.maxY-36)),width:width,height:36)
        // Mask the material itself. The host casts the shadow outside the mask.
        let radius:CGFloat = 11
        let backdrop = NSVisualEffectView(frame:panel.bounds)
        backdrop.material = .popover
        backdrop.state = .active
        backdrop.blendingMode = .withinWindow
        backdrop.maskImage = NSImage(size:panel.bounds.size,flipped:false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
            return true
        }
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = radius
        backdrop.layer?.masksToBounds = true
        backdrop.layer?.borderWidth = 0.5
        backdrop.layer?.borderColor = NSColor.gray.withAlphaComponent(0.38).cgColor
        panel.addSubview(backdrop,positioned:.below,relativeTo:nil)
        panel.layer?.shadowPath = CGPath(roundedRect:panel.bounds,cornerWidth:radius,cornerHeight:radius,transform:nil)
        panel.layer?.shadowColor = NSColor.black.cgColor
        panel.layer?.shadowOpacity = 0.2
        panel.layer?.shadowOffset = CGSize(width:0,height:-2)
        panel.layer?.shadowRadius = 5
        view.addSubview(panel,positioned:.above,relativeTo:nil)
        toolbar=panel
    }
    private func symbol(_ name:String,_ label:String,_ action:Selector)->NSButton {
        let b=NSButton(image:NSImage(systemSymbolName:name,accessibilityDescription:label)!,target:self,action:action)
        b.contentTintColor = .labelColor
        b.toolTip=label
        return b
    }
    @objc private func apply(_ sender:NSButton) { commit(HighlightColor(rawValue:sender.tag)) }
    @objc private func remove() {
        guard let entry=pending else {return}
        if entry.note != nil {
            guard AppDialog.confirmAnnotationRemoval(),ink[entry.id] != nil else {return}
            pending=entry
        }
        commit(nil)
    }
    @objc private func ask() {
        guard let entry=pending else {return}
        dismiss()
        askEntry?(entry)
    }
}
