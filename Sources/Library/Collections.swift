import SwiftUI

private enum SidebarItem: Transferable {
    case file(URL)
    case paper(String)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in SidebarItem.file(url) })
        ProxyRepresentation(importing: { (id: String) in SidebarItem.paper(id) })
    }
}

private final class DropHighlight: ObservableObject {
    @Published var target: String?
    @Published var hovered:String?
    @Published var group:String?
}

extension Reader {
    func removePaper(_ paper:Paper) {
        guard !queue.hasWork(paper.id) else {
            error = "请先在任务列表中停止这篇论文的任务，或等待完成。"
            return
        }
        let clear=NSButton(checkboxWithTitle:"同时删除涉及这篇论文的问答记录",target:nil,action:nil)
        clear.sizeToFit()
        guard AppDialog.confirm("从论文库删除这篇论文吗？",
            "库内 PDF、译文、解读和批注将移到废纸篓，收藏和分组记录将移除。原始文件不受影响。",
            subtitle:"《\(paper.title)》", action:"移到废纸篓", accessory:clear), !queue.hasWork(paper.id),
              paper.id.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else { return }
        tryRemoving(paper,clearChat:clear.state == .on)
    }

    func tryRemoving(_ paper:Paper,clearChat:Bool,trash:(URL)throws->Void = {try FileManager.default.trashItem(at:$0,resultingItemURL:nil)}) {
        guard !queue.hasWork(paper.id), papers.contains(where:{$0.id==paper.id}) else {return}
        if current==paper.id {sourceView.highlights.closeEditor();second.highlights.closeEditor()}
        let remaining = papers.filter { $0.id != paper.id }
        var revised = organizer
        revised.later?.removeAll { $0 == paper.id }
        revised.stars.remove(paper.id)
        revised.unread?.remove(paper.id)
        for i in revised.groups.indices { revised.groups[i].members.remove(paper.id) }
        do {
            try Library.save(revised,to:Self.groupsFile)
            do {
                try Library.save(remaining,to:Self.indexFile)
                if FileManager.default.fileExists(atPath:paper.directory.path) {
                    try trash(paper.directory)
                }
            } catch {
                try Library.save(organizer,to:Self.groupsFile)
                try Library.save(papers,to:Self.indexFile)
                throw error
            }
            organizer = revised
            papers = remaining
            summaries[paper.id]=nil
            if chat.busy {chat.stop()}
            browser.forget(paper.id)
            marks.remove(paper.id)
            contentFlags[paper.id] = nil
            indexedIDs.remove(paper.id)
            if clearChat {chat.removeReferences(paper.id)}
            for job in queue.jobs where job.paperID == paper.id { queue.cancel(job.id) }
            trail.remove(paper.id)
            if chat.back?.id == paper.id { chat.back = nil }
            UserDefaults.standard.removeObject(forKey:paper.id)
            if current == paper.id { clearSelection() }
        } catch { self.error = "删除失败 · " + error.localizedDescription }
    }

    func matches(_ id:String, _ filter:String) -> Bool {
        if filter=="recent" {return browser.recent.contains(id)}
        return organizer.contains(id,in:filter,indexed:indexedIDs.contains(id))
    }

    func changeScope(_ destination: String) {
        browser.refresh()
        scope = destination
        marks.display(destination == "annotations")
        filters = LibraryFilters()
        search = ""
    }

    func organize(_ change:(inout Organizer)->Void) {
        guard canEditLibrary() else { return }
        var updated = organizer
        change(&updated)
        do {
            try Library.save(updated,to:Self.groupsFile)
            organizer = updated
            if !["all","recent","later","stars","annotations","loose","knowledge"].contains(scope) && !organizer.groups.contains(where: { $0.id == scope }) {
                changeScope("all")
            }
        } catch { self.error = error.localizedDescription }
    }
    func star(_ id:String) {
        organize { data in
            if !data.stars.insert(id).inserted { data.stars.remove(id) }
        }
    }
    func include(_ id:String,in group:String,remove:Bool = false,saveForLater:Bool = false) {
        if saveForLater && !remove {
            guard papers.contains(where:{$0.id == id}) else {return}
            organize { data in
                data.saveForLater(id)
                if let i=data.groups.firstIndex(where:{$0.id==group}) {data.groups[i].members.insert(id)}
            }
            return
        }
        if group == "later" {
            guard papers.contains(where: { $0.id == id }) else { return }
            organize { data in
                if remove { data.later?.removeAll { $0 == id } }
                else { data.saveForLater(id) }
            }
            return
        }
        guard let i = organizer.groups.firstIndex(where:{$0.id == group}) else { return }
        organize { data in
            if remove { data.groups[i].members.remove(id) }
            else { data.groups[i].members.insert(id) }
        }
    }
    func editShelf(_ shelf:Shelf? = nil, paper:String? = nil) {
        let title = shelf == nil ? "新建分组" : "重命名分组"
        let detail = paper != nil ? "创建后将所选论文加入此分组。" :
            (shelf == nil ? "为相关论文创建一个分组。" : "修改分组名称不会改变组内论文。")
        guard let name = AppDialog.input(title, detail:detail, placeholder:"分组名称",
                                         initial:shelf?.name ?? "", action:shelf == nil ? "创建" : "保存",
                                         validate:{ [self] value in
            let duplicate = organizer.groups.contains {
                $0.id != shelf?.id && $0.name.localizedCaseInsensitiveCompare(value) == .orderedSame
            }
            return duplicate ? "已有同名分组，请换一个名称。" : nil
        }) else { return }
        let id = shelf?.id ?? UUID().uuidString
        organize { data in
            if let i = data.groups.firstIndex(where: { $0.id == id }) { data.groups[i].name = name }
            else if shelf == nil {
                var group = Shelf(id:id,name:name)
                if let paper { group.members.insert(paper) }
                data.groups.append(group)
            }
        }
        if shelf == nil && organizer.groups.contains(where: { $0.id == id }) { changeScope(id) }
    }
    func deleteShelf(_ shelf:Shelf) {
        guard AppDialog.confirm("删除这个分组吗？",
            "论文、收藏、中文译文和解读都会保留。",
            subtitle:"「\(shelf.name)」", action:"删除分组") else { return }
        organize { $0.groups.removeAll { $0.id == shelf.id } }
    }
}

struct LibrarySearchField: NSViewRepresentable {
    @Binding var text: String
    var label = "搜索论文"
    func makeCoordinator() -> Coordinator { Coordinator($text) }
    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = label + "…"
        field.setAccessibilityLabel(label)
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for:.horizontal)
        return field
    }
    func updateNSView(_ field: NSSearchField, context: Context) {
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else {return}
        if field.stringValue != text { field.stringValue = text }
    }
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        let text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else {return}
            text.wrappedValue = field.stringValue
        }
    }
}

struct LibrarySidebar: View {
    @Environment(\.colorScheme) private var scheme
    @StateObject private var highlight = DropHighlight()
    @EnvironmentObject var reader: Reader
    @AppStorage("sidebar.split") private var split = 0.48
    @GestureState private var shift: CGFloat = 0
    var results:[Paper] {reader.libraryResults}
    var sortMenu:some View {
        Menu {
            Picker("排序方式",selection:$reader.browser.order) {
                ForEach(LibraryOrder.allCases,id:\.self) {order in Text(order.rawValue).tag(order)}
            }.pickerStyle(.inline)
            Divider()
            Picker("顺序",selection:$reader.browser.ascending) {
                Text("升序").tag(true)
                Text("降序").tag(false)
            }.pickerStyle(.inline)
        } label:{Image(systemName:"arrow.up.arrow.down")}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(reader.scope=="recent" || reader.scope=="later")
        .help(reader.scope=="later" ? "按加入稍后阅读的时间倒序显示" : reader.scope=="recent" ? "最近阅读按时间倒序显示":"论文排序")
        .onChange(of:reader.browser.order){reader.browser.refresh()}
        .onChange(of:reader.browser.ascending){reader.browser.refresh()}
    }
    private func target(_ key: String, active: Bool) {
        if active { highlight.target = key }
        else if highlight.target == key { highlight.target = nil }
    }

    private func drop(_ items: [SidebarItem], into destination: String) -> Bool {
        highlight.target = nil
        guard destination != "recent", destination != "annotations" else {return false}
        let urls = items.compactMap { item -> URL? in
            guard case .file(let url) = item, url.isFileURL else { return nil }
            return url
        }
        if !urls.isEmpty {
            return reader.importDrop(urls,to:destination)
        }
        guard case .paper(let id) = items.first, reader.papers.contains(where: { $0.id == id }) else { return false }
        if reader.matches(id,destination) {
            reader.showNotice("已在「"+PaperImport.label(destination,in:reader.organizer)+"」中")
            return true
        }
        if destination == "knowledge", let paper = reader.papers.first(where:{$0.id == id}) {
            if reader.enqueueIndexIfNeeded(paper) { reader.showNotice("正在建立知识库索引",action:.tasks) }
            else if reader.activeStudy(id) != nil { reader.showNotice("论文正在处理",action:.tasks) }
            return true
        }
        if destination == "stars" { reader.organize { $0.stars.insert(id) } }
        else if destination == "later" || reader.organizer.groups.contains(where: { $0.id == destination }) { reader.include(id, in: destination) }
        else { return false }
        if reader.matches(id,destination) {reader.showNotice("已加入「"+PaperImport.label(destination,in:reader.organizer)+"」")}
        return true
    }
    private func filter(_ id:String,_ name:String,_ icon:String,_ count:Int, tint:Color = .blue, group:Shelf? = nil) -> some View {
        let targeted = highlight.target == id
        return HStack(spacing:4) {
            Image(systemName:icon)
                .font(.system(size:13,weight:.regular))
                .foregroundStyle(reader.scope == id ? Color.primary : tint)
                .frame(width:18)
            Text(name).lineLimit(1).padding(.leading,4)
            Spacer(minLength:2)
            if targeted {
                Image(systemName:"plus.circle.fill").accessibilityLabel("松开以加入")
                    .frame(width:24)
            } else {
                Text(String(count)).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    .frame(minWidth:24,alignment:.trailing)
            }
            if let group {
                SidebarActions(name:name,hovered:highlight.group == id) { groupActions(group) }
            } else { Color.clear.frame(width:24,height:28) }
        }
        .padding(.horizontal,6)
        .frame(maxWidth:.infinity,minHeight:30)
        .contentShape(Rectangle())
        .background {
            if targeted {
                let ink = reader.scope == id ? Color.primary : Color.accentColor
                RoundedRectangle(cornerRadius:7,style:.continuous)
                    .fill(ink.opacity(0.13))
                    .strokeBorder(ink,lineWidth:1.5)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: SidebarItem.self) { items, _ in drop(items, into: id) }
            isTargeted: { target(id, active: $0 && id != "recent" && id != "annotations") }
        .listRowInsets(EdgeInsets(top:1,leading:4,bottom:1,trailing:4))
        .tag(id)
    }
    @ViewBuilder private func groupActions(_ group:Shelf) -> some View {
        Button("重命名分组…",systemImage:"pencil") { reader.editShelf(group) }
        Button("删除分组…",systemImage:"trash",role:.destructive) { reader.deleteShelf(group) }
    }
    func groupRow(_ group:Shelf) -> some View {
        filter(group.id,group.name,reader.scope == group.id ? "folder.fill" : "folder",group.members.count,group:group)
            .onHover { inside in
                if inside { highlight.group = group.id }
                else if highlight.group == group.id { highlight.group = nil }
            }
    }
    func paperRow(_ item:Paper) -> some View {
        let saved = reader.matches(item.id,"later")
        let starred = reader.organizer.stars.contains(item.id)
        return HStack(alignment:.top,spacing:8) {
            Image(systemName:saved ? "bookmark.fill":"doc.richtext").font(.system(size:13)).foregroundStyle(saved ? Color.orange : Color.secondary).padding(.top,2)
                .overlay(alignment:.topLeading) {
                    if reader.organizer.unread?.contains(item.id) == true {
                        Circle().fill(Color.green).frame(width:6,height:6).offset(x:-8,y:7)
                            .accessibilityLabel("尚未打开")
                    }
                }
            VStack(alignment:.leading,spacing:5) {
                Text(item.title).lineLimit(2).foregroundStyle(scheme == .dark ? Color.white : Color.primary).help(item.title + "\n" + (reader.summaries[item.id]?.caption ?? "\(item.pages) 页"))
                let detail=reader.summaries[item.id]?.caption ?? "\(item.pages) 页"
                HStack(spacing:5) {
                    Text(detail).lineLimit(1).help(detail)
                    if reader.scope=="recent" {
                        let page=item.id==reader.current ? reader.page:ReadingPlace.load(item.id).page
                        Spacer(minLength:0)
                        Text("\(page+1)/\(item.pages) 页").monospacedDigit().fixedSize()
                    }
                }.font(.caption).foregroundStyle(scheme == .dark ? Color.white.opacity(0.74) : Color.secondary)
                ForEach(reader.queue.jobs.filter { $0.paperID == item.id && $0.active }) { job in
                    JobStatus(job:job)
                }
            }
            Spacer(minLength:0)
            Button { reader.star(item.id) } label: {
                Image(systemName:starred ? "star.fill" : "star").foregroundStyle(starred ? Color.orange : Color.secondary)
            }.buttonStyle(.plain).opacity(starred || highlight.hovered==item.id ? 1:0).allowsHitTesting(starred || highlight.hovered==item.id).help(starred ? "取消收藏" : "收藏")
        }.padding(.vertical,5).contentShape(Rectangle())
        .onHover { inside in
            DispatchQueue.main.async {
                if inside {highlight.hovered=item.id} else if highlight.hovered==item.id {highlight.hovered=nil}
            }
        }
        .draggable(item.id)
        .contextMenu {
            Button(saved ? "移出稍后阅读" : "加入稍后阅读", systemImage:saved ? "bookmark.slash":"bookmark") {
                reader.include(item.id,in:"later",remove:saved)
            }
            Button("论文信息…") { reader.openInfo(item) }
            Divider()
            Menu("管理分组") {
                ForEach(reader.organizer.groups) { g in
                    let included = g.members.contains(item.id)
                    Button { reader.include(item.id,in:g.id,remove:included) } label: {
                        Label(g.name,systemImage:included ? "checkmark" : "folder")
                    }
                }
                Divider()
                Button("新建分组并加入…") { reader.editShelf(paper:item.id) }
            }
            if reader.organizer.groups.contains(where:{$0.id == reader.scope}) {
                Button("从当前分组移除") { reader.include(item.id,in:reader.scope,remove:true) }
            }
            Group {
                if item.indexed {
                    Button("更新知识库索引") { reader.knowledgeAction(item) }
                    Button("移出知识库") { reader.knowledgeAction(item,remove:true) }
                } else {
                    Button("加入知识库") { reader.knowledgeAction(item) }
                }
            }.disabled(reader.activeStudy(item.id) != nil)
            ForEach(reader.queue.jobs.filter { $0.paperID == item.id && $0.active }) { job in
                Button("取消" + job.kind.rawValue) { reader.queue.cancel(job.id) }
            }
            Divider()
            Button("从论文库删除…",role:.destructive) { reader.removePaper(item) }
                .disabled(reader.queue.hasWork(item.id))
        }
    }
    var body: some View {
        GeometryReader { proxy in
          let height = max(1,proxy.size.height)
          let fraction = min(0.65,max(0.30,split + shift / height))
          VStack(spacing:0) {
            List(selection: Binding<String?>(get: { reader.discovering ? nil : reader.scope }, set: { id in
                guard let id else { return }
                reader.returnToLibrary()
                if id != reader.scope { reader.changeScope(id) }
            })) {
                Text("论文库").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.leading,6).selectionDisabled()
                filter("all","全部论文","books.vertical",reader.papers.count)
                filter("recent","最近阅读","clock",reader.browser.recent.count,tint:.teal)
                filter("later","稍后阅读","bookmark",reader.organizer.later?.count ?? 0,tint:.orange)
                filter("stars","我的收藏","star",reader.organizer.stars.count,tint:.yellow)
                filter("annotations","我的批注","highlighter",reader.marks.count,tint:.indigo)
                filter("knowledge","知识库","square.stack.3d.up",reader.indexedIDs.count,tint:.purple)
                filter("loose","未分组","tray",reader.papers.filter { reader.matches($0.id,"loose") }.count,tint:.secondary)
                DiscoveryRows(shelf:reader.discovery.shelf)
                    .selectionDisabled()
                    .listRowInsets(EdgeInsets(top:2,leading:0,bottom:0,trailing:0))
                HStack(spacing:8) {
                    Text("分组").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button { reader.editShelf() } label: {
                        DiscoveryIcon(symbol:"plus")
                            .frame(width:24,height:28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("新建分组").accessibilityLabel("新建分组")
                    .keyboardShortcut("n",modifiers:[.command,.shift])
                }
                .padding(.horizontal,6)
                .listRowInsets(EdgeInsets(top:5,leading:4,bottom:1,trailing:4))
                .selectionDisabled()
                ForEach(reader.organizer.groups) { group in groupRow(group) }
            }
            .listStyle(.sidebar)
            .frame(height:height * fraction)
            Divider()
            if reader.scope == "annotations" {
                AnnotationBrowser(catalog:reader.marks)
            } else {
                VStack(spacing: 0) {
                    let items = results
                    HStack(spacing:6) {
                        LibrarySearchField(text:$reader.search)
                            .help("在当前分组搜索标题、作者、年份、刊会、DOI、arXiv 或文件名")
                        if reader.current != nil {
                            Button {reader.locateCurrent()} label:{Image(systemName:"scope")}
                                .buttonStyle(.plain).accessibilityLabel("定位当前论文").help("定位当前论文")
                        }
                        LibraryFilterButton()
                        sortMenu
                    }.padding(10)
                    let selection = Binding<String?>(
                        get: { reader.discovering ? nil : LibrarySelection.highlighted(reader.current, in:items) },
                        set: { id in
                            guard let id, reader.discovering || id != reader.current, items.contains(where: { $0.id == id }) else { return }
                            reader.select(id)
                        }
                    )
                    ScrollViewReader { proxy in
                        List(selection:selection) {
                            ForEach(items) { item in paperRow(item).tag(item.id) }
                        }.listStyle(.sidebar).id(reader.scope)
                        .task(id:reader.locateRequest) {
                            guard reader.locateRequest>0, let id=reader.current else {return}
                            await Task.yield()
                            if !Task.isCancelled {proxy.scrollTo(id,anchor:.center)}
                        }
                    }
                    .overlay {
                        if items.isEmpty {
                            if !reader.filters.isEmpty || !reader.search.isEmpty {
                                VStack(spacing: 8) {
                                    Label("没有匹配的论文",systemImage:"magnifyingglass").foregroundStyle(.secondary)
                                    Button("清除条件") { reader.filters = LibraryFilters(); reader.search = "" }.buttonStyle(.link)
                                }
                            } else {
                                Label(reader.scope=="recent" ? "还没有阅读记录" : reader.scope=="later" ? "拖入论文以稍后阅读" : "拖入 PDF 以导入",
                                      systemImage:reader.scope=="later" ? "bookmark":"doc.badge.plus")
                                    .foregroundStyle(.secondary).allowsHitTesting(false)
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Button { reader.choose() } label: { Label("导入 PDF",systemImage:"plus.circle") }.buttonStyle(.plain)
                        Spacer()
                        Text("\(items.count) 篇").font(.caption).foregroundStyle(.secondary)
                        ListExportButton(label:"导出当前列表 · BibTeX",disabled:items.isEmpty) {
                            reader.previewExport(WritingExport(content:.references(items),title:"YuReader - 论文引用"))
                        }
                    }.padding(13)
                }
                .contentShape(Rectangle())
                .overlay {
                    if highlight.target == "list" {
                        RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 2).padding(3).allowsHitTesting(false)
                    }
                }
                .dropDestination(for: URL.self) { urls, _ in drop(urls.map(SidebarItem.file), into: reader.scope=="recent" ? "all":reader.scope) }
                    isTargeted: { target("list", active: $0) }
            }
          }
          .overlay(alignment:.top) {
              Color.clear.frame(height:10).contentShape(Rectangle())
                  .background(ResizeCursor(vertical:true))
                  .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
                      .updating($shift) { value,offset,_ in offset = value.translation.height }
                      .onEnded { split = min(0.65,max(0.30,split + $0.translation.height / height)) })
                  .onTapGesture(count:2) { split = 0.48 }
                  .help("拖动调整侧栏高度，双击复位")
                  .accessibilityElement().accessibilityLabel("侧栏分隔线")
                  .accessibilityAdjustableAction { split = min(0.65,max(0.30,split + ($0 == .increment ? 0.05 : -0.05))) }
                  .offset(y:height * fraction - 5)
          }
        }
    }
}

struct ReadingDrop: ViewModifier {
    @EnvironmentObject private var reader: Reader
    @StateObject private var highlight = DropHighlight()

    func body(content: Content) -> some View {
        content.frame(maxWidth:.infinity,maxHeight:.infinity)
            .contentShape(Rectangle())
            .overlay {
                if highlight.target != nil {
                    let name = PaperImport.label(reader.scope,in:reader.organizer)
                    RoundedRectangle(cornerRadius:15)
                        .fill(Color.accentColor.opacity(0.075))
                        .strokeBorder(Color.accentColor,style:StrokeStyle(lineWidth:2,dash:[7,4]))
                        .overlay {
                            Label("松开以导入「" + name + "」",systemImage:"doc.badge.plus")
                                .font(.headline).lineLimit(1).padding()
                                .background(.regularMaterial,in:Capsule()).padding()
                        }.padding(10).allowsHitTesting(false)
                }
            }
            .dropDestination(for:URL.self) { urls,_ in
                highlight.target = nil
                return reader.importDrop(urls,to:reader.scope,openSingle:true)
            } isTargeted: { highlight.target = $0 ? "desk" : nil }
    }
}
