import SwiftUI
import PDFKit

@MainActor final class AnnotationHistory:ObservableObject {
    private struct Change {
        weak var owner:HighlightController?
        let before:TextHighlight?
        var after:TextHighlight?
        let session:UUID?
    }
    private var past=[Change]()
    private var future=[Change]()
    var canUndo:Bool {!past.isEmpty}
    var canRedo:Bool {!future.isEmpty}

    func record(_ owner:HighlightController, before:TextHighlight?, after:TextHighlight?, session:UUID?) {
        objectWillChange.send()
        if let session,past.last?.session==session {
            past[past.count-1].after=after
        } else {
            past.append(Change(owner:owner,before:before,after:after,session:session))
            if past.count>100 {past.removeFirst()}
        }
        future.removeAll()
    }

    func reset() {
        objectWillChange.send()
        past.removeAll()
        future.removeAll()
    }

    func step(redo:Bool) {
        guard let change=redo ? future.last:past.last,let owner=change.owner,
              let id=change.before?.id ?? change.after?.id else {return}
        owner.closeEditor()
        guard owner.replace(id,with:redo ? change.after:change.before,register:false) else {return}
        owner.dismiss()
        objectWillChange.send()
        if redo {past.append(future.removeLast())}
        else {future.append(past.removeLast())}
    }
}

@MainActor final class AnnotationEditor:NSViewController,NSTextViewDelegate,NSPopoverDelegate {
    // Keep text editing local to the popover, separate from PDF annotation history.
    private let textHistory = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { textHistory }
    let input=NSTextView()
    private let status=NSTextField(labelWithString:"自动保存")
    private let entry:TextHighlight
    private weak var owner:HighlightController?
    private weak var popup:NSPopover?
    private let session=UUID()
    private var delayed:Task<Void,Never>?
    private var original:String
    private let translated:Bool

    init(_ mark:TextHighlight,owner:HighlightController,translated:Bool) {
        entry=mark
        original=mark.note ?? ""
        self.translated=translated
        self.owner=owner
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder){fatalError()}
    override func loadView() {
        let box=NSView(frame:NSRect(x:0,y:0,width:316,height:236))
        let title=NSTextField(labelWithString:"\(translated ? "中文":"原文") · 第 \((entry.lines.first?.page ?? 0)+1) 页")
        title.font = .systemFont(ofSize:13,weight:.semibold)
        title.frame=NSRect(x:36,y:202,width:248,height:19)
        let dot=NSView(frame:NSRect(x:17,y:206,width:12,height:12))
        dot.wantsLayer=true
        dot.layer?.backgroundColor=entry.color.ink.cgColor
        dot.layer?.cornerRadius=6
        let quote=NSTextField(wrappingLabelWithString:String(entry.text.prefix(250)))
        quote.maximumNumberOfLines=2
        quote.lineBreakMode = .byTruncatingTail
        quote.textColor = .secondaryLabelColor
        quote.frame=NSRect(x:16,y:159,width:284,height:37)
        let scroll=NSScrollView(frame:NSRect(x:14,y:48,width:288,height:104))
        scroll.hasVerticalScroller=true
        scroll.autohidesScrollers=true
        scroll.wantsLayer=true
        scroll.layer?.cornerRadius=8
        scroll.layer?.masksToBounds=true
        input.isRichText=false
        input.allowsUndo=true
        input.font = .systemFont(ofSize:14)
        input.textContainerInset=NSSize(width:5,height:8)
        input.frame=scroll.contentView.bounds
        input.isVerticallyResizable=true
        input.autoresizingMask=[.width]
        input.textContainer?.widthTracksTextView=true
        input.string=original
        input.delegate=self
        input.setAccessibilityLabel("批注备注")
        scroll.documentView=input
        let done=NSButton(title:"完成",target:self,action:#selector(finish))
        done.frame=NSRect(x:234,y:10,width:70,height:30)
        done.bezelStyle = .rounded
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize:11)
        status.frame=NSRect(x:17,y:16,width:210,height:16)
        for item in [title,dot,quote,scroll,status,done] {box.addSubview(item)}
        view=box
    }
    func show(_ pop:NSPopover,at rect:CGRect,in view:NSView) {
        popup=pop
        pop.contentViewController=self
        pop.behavior = .transient
        pop.delegate=self
        pop.show(relativeTo:rect,of:view,preferredEdge:.maxY)
        input.window?.makeFirstResponder(input)
        input.setSelectedRange(NSRange(location:input.string.utf16.count,length:0))
    }
    func textDidChange(_ notification:Notification) {
        delayed?.cancel()
        guard !input.hasMarkedText() else {return}
        owner?.stage(entry.id,text:input.string)
        status.stringValue="正在保存…"
        delayed=Task { @MainActor [weak self] in
            do {try await Task.sleep(for:.milliseconds(220))} catch {return}
            _=self?.flush()
        }
    }
    @discardableResult func flush()->Bool {
        delayed?.cancel()
        guard !input.hasMarkedText() else {return false}
        let text=input.string
        guard text != original else {owner?.clearDraft();status.stringValue="已保存";return true}
        var changed=entry
        changed.note=text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? nil:text
        guard owner?.replace(entry.id,with:changed,session:session)==true else {
            status.stringValue="保存失败，请重试"
            return false
        }
        owner?.clearDraft()
        original=text
        status.stringValue="已保存"
        return true
    }
    @objc func finish(){if flush(){popup?.performClose(nil)}}
    func textView(_ textView:NSTextView,doCommandBy selector:Selector)->Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)),!textView.hasMarkedText() else {return false}
        finish()
        return true
    }
    func popoverShouldClose(_ popover:NSPopover)->Bool {flush()}
    func popoverWillClose(_ notification:Notification){flush()}
    func popoverDidClose(_ notification:Notification){owner?.editorDidClose(self)}
}

struct AnnotationRow:Identifiable {
    let entry:TextHighlight
    let translated:Bool
    var id:UUID {entry.id}
    var page:Int {entry.lines[0].page}
    var label:String {"\(translated ? "中文":"原文") · 第 \(page+1) 页"}
}

extension Reader {
    func annotationRows(scope:PDFScope = .both)->[AnnotationRow] {
        var rows=[AnnotationRow]()
        if scope != .chinese {rows=sourceView.highlights.records.map{AnnotationRow(entry:$0,translated:false)}}
        if scope != .original && available {
            if second.document == nil,let paper {loadTranslationForMarks(paper)}
            rows += second.highlights.records.map{AnnotationRow(entry:$0,translated:true)}
        }
        return rows.sorted { a,b in
            if a.page != b.page {return a.page<b.page}
            if a.translated != b.translated {return !a.translated}
            let x=a.entry.lines[0].rect,y=b.entry.lines[0].rect
            if x.maxY != y.maxY {return x.maxY>y.maxY}
            return x.minX<y.minX
        }
    }
    func locateAnnotation(_ row:AnnotationRow) {
        let v=row.translated ? second:sourceView
        guard v.highlights.records.contains(where:{$0.id==row.id}),
              let page=v.document?.page(at:row.page) else {return}
        markLocation()
        sourceView.highlights.dismiss()
        second.highlights.dismiss()
        if !dual {switchPDF(row.translated ? .chinese:.original)}
        layoutPDFs()
        let box=row.entry.lines[0].rect
        jump(to:page,at:CGPoint(x:box.midX,y:box.maxY),in:v,padding:0.25,record:false)
        moving=true
        v.highlights.flash(row.entry)
        moving=false
    }
}

private final class AnnotationListState:ObservableObject {
    @Published var archived=[TextHighlight]()
    @Published var previous=false
    @Published var open=false
    @Published var scope=PDFScope.both
    @Published var rows=[AnnotationRow]()
}

struct AnnotationButton:View {
    @EnvironmentObject private var reader:Reader
    @ObservedObject var history:AnnotationHistory
    @StateObject private var panel=AnnotationListState()
    var body:some View {
        Button {
            panel.scope = .both
            panel.rows=reader.annotationRows()
            panel.previous=false
            panel.archived=reader.archivedAnnotations()
            panel.open=true
        } label:{
            Image(systemName:"note.text").foregroundStyle(panel.open ? Color.accentColor:Color.primary)
        }.help("批注").accessibilityLabel("批注")
        .popover(isPresented:$panel.open) {
            VStack(spacing:10) {
                HStack {
                    Text("批注").font(.headline)
                    Text("\(panel.previous ? panel.archived.count:panel.rows.count)").foregroundStyle(.secondary)
                    Spacer()
                    if !panel.archived.isEmpty {
                        Button(panel.previous ? "返回":"旧译文"){panel.previous.toggle()}
                            .buttonStyle(.borderless)
                    }
                    Button {history.step(redo:false)} label:{Image(systemName:"arrow.uturn.backward")}
                        .disabled(!history.canUndo).help("撤销批注 ⌘Z")
                    Button {history.step(redo:true)} label:{Image(systemName:"arrow.uturn.forward")}
                        .disabled(!history.canRedo).help("重做批注 ⇧⌘Z")
                }
                if reader.available && !panel.previous {
                    Picker("范围",selection:$panel.scope) {
                        ForEach([PDFScope.both,.original,.chinese],id:\.self){Text($0.rawValue).tag($0)}
                    }.pickerStyle(.segmented).labelsHidden()
                }
                Group {
                    if panel.previous {
                        ArchivePanel(entries:panel.archived,history:history).environmentObject(reader)
                    } else if panel.rows.isEmpty {
                        ContentUnavailableView("暂无批注",systemImage:"highlighter",description:Text("拖选 PDF 文字，添加高亮或备注"))
                    } else {
                        ScrollView {
                            LazyVStack(alignment:.leading,spacing:0) {
                                ForEach(panel.rows){row in
                                    HStack {
                                    Button {
                                        panel.open=false
                                        reader.locateAnnotation(row)
                                    } label:{
                                        VStack(alignment:.leading,spacing:5){
                                            HStack {
                                                Circle().fill(Color(nsColor:row.entry.color.ink)).frame(width:10,height:10)
                                                Text(row.label).font(.caption).foregroundStyle(.secondary)
                                            }
                                            Text(row.entry.text).lineLimit(2)
                                            if let note=row.entry.note {
                                                Label(note,systemImage:"note.text").lineLimit(2).foregroundStyle(.secondary)
                                            }
                                        }.multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
                                        .padding(.vertical,10).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    Button {panel.open=false;reader.askAnnotation(row)} label:{Image(systemName:"bubble.left")}
                                        .buttonStyle(.borderless).help("只引用论文文字，不发送备注")
                                    }
                                    Divider()
                                }
                            }
                        }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }.padding(14).frame(width:338,height:390)
            .onChange(of:panel.scope){panel.rows=reader.annotationRows(scope:panel.scope)}
            .onReceive(history.objectWillChange){_ in if panel.open {panel.rows=reader.annotationRows(scope:panel.scope)}}
        }.onChange(of:reader.translationRevision){panel.open=false}
        .onChange(of:reader.current){panel.open=false;panel.rows=[]}
    }
}

extension Reader {
    func archivedAnnotations()->[TextHighlight] {
        guard let paper else {return []}
        do {
            let current=Dictionary(uniqueKeysWithValues:second.highlights.records.map{($0.id,$0)})
            return try AnnotationStore.archived(in:paper.directory,excluding:second.highlights.file) {self.showNotice("部分旧译文批注无法读取，原文件已保留")}
                .filter{current[$0.id]?.note != $0.note || current[$0.id]==nil}
        } catch {
            showNotice("部分旧译文批注无法读取，原文件已保留")
            return []
        }
    }

    @discardableResult func reconnect(_ old:TextHighlight)->Bool {
        let h=second.highlights
        guard chinese || dual,let selection=second.currentSelection,let doc=second.document,
              var mark=TextHighlight(selection,in:doc) else {
            showNotice("请先在当前中文译文中选中文字")
            return false
        }
        guard !h.records.contains(where:{$0.id==old.id || $0.lines==mark.lines}) else {
            showNotice("此批注或选区已有标记，未覆盖现有内容")
            return false
        }
        mark.id=old.id
        mark.color=old.color
        mark.note=old.note
        guard h.replace(mark.id,with:mark) else {return false}
        h.dismiss()
        second.clearSelection()
        return true
    }
}

private struct ArchivePanel:View {
    @EnvironmentObject private var reader:Reader
    let entries:[TextHighlight]
    @ObservedObject var history:AnnotationHistory

    var body:some View {
        Text("旧译文的位置可能已变化。先在新译文中选中文字，再点「关联选区」。")
            .font(.caption).foregroundStyle(.secondary)
        ScrollView {
            LazyVStack(alignment:.leading,spacing:10) {
                ForEach(entries,id:\.id) {entry in
                    let linked=reader.second.highlights.records.contains{$0.id==entry.id}
                    HStack {
                        Circle().fill(Color(nsColor:entry.color.ink)).frame(width:9,height:9)
                        Text("旧译文 · 第 \(entry.lines[0].page+1) 页").foregroundStyle(.secondary)
                        Spacer()
                        Button(linked ? "已关联":"关联选区") {
                            reader.reconnect(entry)
                        }.disabled(linked)
                    }
                    Text(entry.text).textSelection(.enabled)
                    if let note=entry.note {Text(note).foregroundStyle(.secondary).textSelection(.enabled)}
                    Divider()
                }
            }
        }
    }
}
