import SwiftUI
import PDFKit

struct Chapter {
    let title: String
    let depth: Int
    let destination: PDFDestination
    let index: Int

    static func current(in items:[Chapter], page:Int, top:CGFloat?) -> Int? {
        var best:Int?
        for (i,chapter) in items.enumerated() where chapter.index <= page {
            if chapter.index == page {
                if let top {
                    if chapter.destination.point.y < top - 2 {continue}
                } else if let prev=best, items[prev].index==page {continue}
            }
            if let prev=best, items[prev].index > chapter.index {continue}
            best=i
        }
        return best
    }

    static func list(_ root: PDFOutline?, depth: Int = 0) -> [Self] {
        guard let root, depth < 32 else { return [] }
        var entries = [Self]()
        for i in 0..<root.numberOfChildren {
            guard let child = root.child(at:i) else { continue }
            if let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination,
               let page = destination.page, let doc=page.document, doc.index(for:page) != NSNotFound {
                entries.append(Self(title:child.label ?? page.label ?? "章节", depth:depth, destination:destination,index:doc.index(for:page)))
            }
            entries += list(child,depth:depth+1)
        }
        return entries
    }
}

@MainActor private final class Navigator:ObservableObject {
    @Published var outline=false
    @Published var editing=false
    @Published var input=""
    @Published var chapters=[Chapter]()
    @Published var fallback=false
    @Published var cursor:Int?
    var current:Int?
}

private final class PDFQueryField:NSSearchField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else {return}
        // Begin editing during attachment when AppKit has already activated the window.
        if window.isKeyWindow, window.makeFirstResponder(self), currentEditor() != nil { return }
        requestFocus()
    }
    func requestFocus() {
        DispatchQueue.main.async { [weak self] in
            guard let self,let window,(currentEditor() as? NSTextView)?.hasMarkedText() != true else {return}
            window.makeFirstResponder(self)
            selectText(nil)
        }
    }
}

private struct FindField:NSViewRepresentable {
    @ObservedObject var find:PDFSearch
    let reader:Reader
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:NSSearchField,context:Context)->CGSize? {
        CGSize(width:proposal.width ?? 160,height:24)
    }
    func makeNSView(context:Context)->NSSearchField {
        let field=PDFQueryField()
        field.delegate=context.coordinator
        context.coordinator.install(field)
        field.stringValue=find.query
        field.focusRingType = .none
        return field
    }
    static func dismantleNSView(_ field:NSSearchField,coordinator:Coordinator) {
        if let monitor=coordinator.monitor {NSEvent.removeMonitor(monitor)}
    }
    func updateNSView(_ field:NSSearchField,context:Context) {
        let coordinator=context.coordinator
        coordinator.owner=self
        field.placeholderString=reader.dual ? "搜索 PDF":reader.chinese ? "搜索中文译文":"搜索原文"
        if coordinator.focus != find.focus {
            let refocusing=coordinator.focus != -1
            coordinator.focus=find.focus
            if refocusing, field.window != nil {(field as? PDFQueryField)?.requestFocus()}
        }
    }
    final class Coordinator:NSObject,NSSearchFieldDelegate {
        var owner:FindField
        var focus = -1
        var monitor:Any?
        // AppKit can turn both Return variants into the same field-editor command.
        func install(_ field:NSSearchField) {
            monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self,weak field] e in
                guard let self,let field,e.window===field.window,
                      let editor=field.currentEditor() as? NSTextView,
                      editor===field.window?.firstResponder,!editor.hasMarkedText(),
                      e.keyCode==36 || e.keyCode==76 ||
                      (e.modifierFlags.contains(.command) && e.charactersIgnoringModifiers?.lowercased()=="g") else {return e}
                MainActor.assumeIsolated {self.owner.find.move(e.modifierFlags.contains(.shift) ? -1:1,in:self.owner.reader)}
                return nil
            }
        }
        init(_ owner:FindField){self.owner=owner}
        func controlTextDidChange(_ notification:Notification) {
            guard let field=notification.object as? NSSearchField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else {return}
            owner.find.query=field.stringValue
            if let paper=owner.reader.paper {owner.find.search(paper)}
        }
        func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool {
            guard !textView.hasMarkedText() else {return false}
            switch command {
            case #selector(NSResponder.insertNewline(_:)),#selector(NSResponder.insertLineBreak(_:)):
                let previous=command == #selector(NSResponder.insertLineBreak(_:)) || NSApp.currentEvent?.modifierFlags.contains(.shift)==true
                owner.find.move(previous ? -1:1,in:owner.reader)
            case #selector(NSResponder.cancelOperation(_:)):owner.find.close()
            default:return false
            }
            return true
        }
    }
}

struct ReadingBar:View {
    @EnvironmentObject private var reader:Reader
    @StateObject private var nav=Navigator()
    let paper:Paper
    @ObservedObject var find:PDFSearch

    @FocusState private var outlineFocused:Bool
    private func snippet(_ text:String)->Text {
        var label=AttributedString(text)
        if let range=label.range(of:find.query,options:[.caseInsensitive,.widthInsensitive]) {
            label[range].backgroundColor=Color.orange.opacity(0.32)
        }
        return Text(label)
    }
    private var matches:some View {
        ScrollViewReader {proxy in
            ScrollView {
                LazyVStack(spacing:2) {
                    ForEach(find.results.indices,id:\.self) {i in
                        if find.results.indices.contains(i) {
                            let hit=find.results[i]
                            Button {find.jump(i,in:reader)} label:{
                                HStack(alignment:.top) {
                                    Text("\(hit.translated ? "中文":"原文") · \(hit.page+1)").font(.caption).foregroundStyle(.secondary).frame(width:66)
                                    snippet(hit.snippet).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength:0)
                                }.padding(7).contentShape(Rectangle())
                                .background(Color.accentColor.opacity(find.selected==i ? 0.14:0),in:RoundedRectangle(cornerRadius:6))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.onAppear {if let i=find.selected {proxy.scrollTo(i)}}
        }.padding(10).frame(width:350,height:260)
    }
    private var status:String {
        if find.results.isEmpty {
            if find.running {return "搜索中…"}
            if find.query.isEmpty {return ""}
            return find.message.isEmpty ? "无匹配":find.message
        }
        guard let index=find.selected else {return "\(find.results.count) 处"}
        return "\(index+1) / \(find.results.count)"
    }
    private var searchRow:some View {
        VStack(spacing:3) {
            HStack(spacing:7) {
                FindField(find:find,reader:reader).frame(minWidth:68,maxWidth:.infinity).frame(height:24)
                if reader.dual {
                    Picker("范围",selection:$find.scope) {
                        ForEach(PDFScope.allCases,id:\.self){Text($0.rawValue).tag($0)}
                    }.labelsHidden().pickerStyle(.segmented).frame(width:152)
                    .onChange(of:find.scope){find.search(paper);find.focus+=1}
                }
                HStack(spacing:3) {
                    if find.running {ProgressView().controlSize(.mini)}
                    if !find.results.isEmpty {
                        Button(status){find.expanded.toggle()}
                            .popover(isPresented:$find.expanded){matches}
                    } else {
                        Text(find.message.isEmpty ? status : (find.message.contains("文字层") ? "无文字层":"读取失败"))
                            .foregroundStyle(.secondary)
                    }
                    if !find.message.isEmpty && !find.results.isEmpty {Image(systemName:"info.circle")}
                }.font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
                    .frame(width:94,height:24,alignment:.trailing)
                    .help(find.message.isEmpty ? (find.results.isEmpty ? status:"显示匹配列表") : find.message)
                Button {find.move(-1,in:reader)} label:{Image(systemName:"chevron.up")}.disabled(find.results.isEmpty).help("上一处 ⇧⌘G")
                Button {find.move(1,in:reader)} label:{Image(systemName:"chevron.down")}.disabled(find.results.isEmpty).help("下一处 ⌘G")
                Button {find.close()} label:{Image(systemName:"xmark.circle.fill")}.help("关闭搜索 Esc")
            }
        }.padding(.horizontal,10).frame(height:36)
    }

    private func openOutline() {
        let view=reader.activePDF, index=reader.activePage
        let top=view.document?.page(at:index).flatMap { page -> CGFloat? in
            guard !nav.fallback, page.rotation==0 else {return nil}
            let y=view.isFlipped ? view.bounds.minY+view.bounds.height*0.18:view.bounds.maxY-view.bounds.height*0.18
            return view.convert(CGPoint(x:view.bounds.midX,y:y),to:page).y
        }
        nav.current=Chapter.current(in:nav.chapters,page:index,top:top)
        nav.cursor=nav.current
        nav.outline=true
    }

    private func chooseChapter(_ index:Int) {
        guard nav.chapters.indices.contains(index) else {return}
        let entry=nav.chapters[index], view=reader.activePDF
        if nav.fallback {
            reader.goActive(entry.index,in:view)
        } else if let page=entry.destination.page {
            reader.jump(to:page,at:entry.destination.point,in:view,padding:0.02)
        }
        nav.outline=false
    }

    private var outlinePanel: some View {
        VStack(alignment:.leading) {
            HStack {
                Text("论文目录").font(.headline)
                Spacer()
                Text(nav.fallback ? "中文 · 参考原文页码" : (reader.activePDF === reader.second ? "中文":"原文"))
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:2) {
                        ForEach(Array(nav.chapters.enumerated()),id:\.offset) { index,entry in
                            Button {chooseChapter(index)} label: {
                                HStack {
                                    Text(entry.title).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer()
                                    if nav.current==index {Image(systemName:"checkmark").foregroundStyle(Color.accentColor)}
                                    Text(String(entry.index+1)).foregroundStyle(.secondary)
                                }.padding(.leading,CGFloat(min(entry.depth,6))*12).padding(7)
                                    .background(Color.accentColor.opacity(nav.cursor==index ? 0.15:0),in:RoundedRectangle(cornerRadius:6))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).focusable(false).help(entry.title).id(index)
                        }
                    }
                }.focusable().focusEffectDisabled().focused($outlineFocused)
                .onAppear {
                    outlineFocused=true
                    if let index=nav.cursor {proxy.scrollTo(index,anchor:.center)}
                }
                .onChange(of:nav.cursor) {if let index=nav.cursor {proxy.scrollTo(index)}}
                .onKeyPress(.downArrow) {nav.cursor=min(nav.chapters.count-1,(nav.cursor ?? -1)+1);return .handled}
                .onKeyPress(.upArrow) {nav.cursor=max(0,(nav.cursor ?? 1)-1);return .handled}
                .onKeyPress(.return) {if let index=nav.cursor {chooseChapter(index)};return .handled}
                .onKeyPress(.escape) {nav.outline=false;return .handled}
            }
        }.padding(10).frame(width:330,height:360)
    }

    private var navigation:some View {
        HStack(spacing:9) {
            Button { reader.navigate(forward:false) } label: { Image(systemName:"arrow.left") }
                .keyboardShortcut("[").disabled(reader.trail.past.isEmpty).help("后退 ⌘[")
            Button { reader.navigate(forward:true) } label: { Image(systemName:"arrow.right") }
                .keyboardShortcut("]").disabled(reader.trail.future.isEmpty).help("前进 ⌘]")
            Spacer(minLength:0)
            Button { reader.goActive(reader.activePage-1) } label: { Image(systemName:"chevron.left") }
                .disabled(reader.activePage == 0).help("上一页")
            Button {
                nav.input = String(reader.activePage+1)
                nav.editing = true
            } label:{
                if reader.dual && !reader.synced {
                    HStack(spacing:9) {
                        Text("原文 \(reader.page+1)").foregroundStyle(reader.rightActive ? Color.secondary:Color.accentColor)
                        Text("中文 \((reader.otherPosition?.page ?? reader.page)+1)").foregroundStyle(reader.rightActive ? Color.accentColor:Color.secondary)
                    }
                } else {Text("\(reader.activePage+1) / \(paper.pages)")}
            }.monospacedDigit().help("跳转到当前栏指定页").popover(isPresented:$nav.editing) {
                TextField("页码 1–\(paper.pages)",text:$nav.input)
                    .onSubmit {
                        guard let number = Int(nav.input), (1...paper.pages).contains(number) else { NSSound.beep(); return }
                        reader.goActive(number-1)
                        nav.editing = false
                    }.frame(width:110).padding()
            }
            Button { reader.goActive(reader.activePage+1) } label: { Image(systemName:"chevron.right") }
                .disabled(reader.activePage+1 >= paper.pages).help("下一页")
            Spacer(minLength:0)
            AnnotationButton(history:reader.annotationHistory)
            if !nav.chapters.isEmpty {
                Button { openOutline() } label: { Image(systemName:"list.bullet.indent") }
                    .help("论文目录").popover(isPresented:$nav.outline) { outlinePanel }
            }
            Button {if find.visible {find.close()} else {reader.showFind()}} label:{
                Image(systemName:"magnifyingglass").foregroundStyle(find.visible ? Color.accentColor:Color.primary)
            }.help("搜索 PDF ⌘F")
        }.padding(.horizontal,10).frame(height:34)
    }
    var body:some View {
        VStack(spacing:0) {
            if find.visible {searchRow;Divider()}
            navigation
        }.buttonStyle(.borderless)
        .onChange(of:reader.activePDF.document,initial:true) {
            nav.outline=false
            nav.editing=false
            let active=reader.activePDF
            var chapters=Chapter.list(active.document?.outlineRoot)
            nav.fallback=chapters.isEmpty && active === reader.second && active.document?.pageCount==reader.sourceView.document?.pageCount
            if nav.fallback {chapters=Chapter.list(reader.sourceView.document?.outlineRoot)}
            nav.chapters=chapters
        }
        .onDisappear {find.close()}
    }
}
