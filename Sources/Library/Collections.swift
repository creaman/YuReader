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
}

extension Reader {
    func removePaper(_ paper:Paper) {
        guard !queue.hasWork(paper.id) else {
            error = "请先在任务列表中停止这篇论文的任务，或等待完成。"
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "从论文库删除《\(paper.title)》？"
        alert.informativeText = "应用内的 PDF 副本、译文、解读和批注将移到废纸篓，并移除收藏和分组记录。最初导入的文件不受影响。"
        alert.addButton(withTitle:"取消")
        let clear=NSButton(checkboxWithTitle:"同时删除涉及这篇论文的问答记录",target:nil,action:nil)
        clear.sizeToFit()
        alert.accessoryView=clear
        alert.addButton(withTitle:"移到废纸篓").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn, !queue.hasWork(paper.id),
              paper.id.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else { return }
        tryRemoving(paper,clearChat:clear.state == .on)
    }

    func tryRemoving(_ paper:Paper,clearChat:Bool,trash:(URL)throws->Void = {try FileManager.default.trashItem(at:$0,resultingItemURL:nil)}) {
        guard !queue.hasWork(paper.id), papers.contains(where:{$0.id==paper.id}) else {return}
        if current==paper.id {sourceView.highlights.closeEditor();second.highlights.closeEditor()}
        let remaining = papers.filter { $0.id != paper.id }
        var revised = organizer
        revised.stars.remove(paper.id)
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
        search = ""
    }

    func organize(_ change:(inout Organizer)->Void) {
        guard canEditLibrary() else { return }
        var updated = organizer
        change(&updated)
        do {
            try Library.save(updated,to:Self.groupsFile)
            organizer = updated
            if !["all","recent","stars","loose","knowledge"].contains(scope) && !organizer.groups.contains(where: { $0.id == scope }) {
                changeScope("all")
            }
        } catch { self.error = error.localizedDescription }
    }
    func star(_ id:String) {
        organize { data in
            if !data.stars.insert(id).inserted { data.stars.remove(id) }
        }
    }
    func include(_ id:String,in group:String,remove:Bool = false) {
        guard let i = organizer.groups.firstIndex(where:{$0.id == group}) else { return }
        organize { data in
            if remove { data.groups[i].members.remove(id) }
            else { data.groups[i].members.insert(id) }
        }
    }
    func editShelf(_ shelf:Shelf? = nil, paper:String? = nil) {
        let alert = NSAlert()
        alert.messageText = shelf == nil ? "新建分组" : "重命名分组"
        let field = NSTextField(frame:NSRect(x:0,y:0,width:300,height:26))
        field.stringValue = shelf?.name ?? ""
        field.placeholderString = "例如  多智能体协作"
        alert.accessoryView = field
        alert.addButton(withTitle:"保存")
        alert.addButton(withTitle:"取消")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty, !organizer.groups.contains(where: { $0.id != shelf?.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            error = "分组名称不能为空或重复。"
            return
        }
        var group = shelf ?? Shelf(name:name)
        group.name = name
        if let paper { group.members.insert(paper) }
        organize { data in
            if let i = data.groups.firstIndex(where:{$0.id == group.id}) { data.groups[i] = group }
            else { data.groups.append(group) }
        }
        if shelf == nil && organizer.groups.contains(where:{$0.id == group.id}) { changeScope(group.id) }
    }
    func deleteShelf(_ shelf:Shelf) {
        let alert = NSAlert()
        alert.messageText = "删除分组「\(shelf.name)」？"
        alert.informativeText = "论文、收藏、中文译文和解读都会保留。"
        alert.addButton(withTitle:"取消")
        alert.addButton(withTitle:"删除分组")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        organize { $0.groups.removeAll { $0.id == shelf.id } }
    }
}

struct LibrarySidebar: View {
    @Environment(\.colorScheme) private var scheme
    @StateObject private var highlight = DropHighlight()
    @EnvironmentObject var reader: Reader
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
        .disabled(reader.scope=="recent")
        .help(reader.scope=="recent" ? "最近阅读按时间倒序显示":"论文排序")
        .onChange(of:reader.browser.order){reader.browser.refresh()}
        .onChange(of:reader.browser.ascending){reader.browser.refresh()}
    }
    private func target(_ key: String, active: Bool) {
        if active { highlight.target = key }
        else if highlight.target == key { highlight.target = nil }
    }

    private func drop(_ items: [SidebarItem], into destination: String) -> Bool {
        highlight.target = nil
        guard destination != "recent" else {return false}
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
        if destination == "stars" { reader.organize { $0.stars.insert(id) } }
        else if reader.organizer.groups.contains(where: { $0.id == destination }) { reader.include(id, in: destination) }
        else { return false }
        if reader.matches(id,destination) {reader.showNotice("已加入「"+PaperImport.label(destination,in:reader.organizer)+"」")}
        return true
    }
    func filter(_ id:String,_ name:String,_ icon:String,_ count:Int) -> some View {
        Button {
            reader.changeScope(id)
        } label: {
            HStack(spacing:8) {
                Image(systemName:icon).frame(width:19).foregroundStyle(id == "stars" ? Color.orange : Color.accentColor)
                Text(name).lineLimit(1)
                Spacer()
                Text(String(count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }.padding(.horizontal,9).frame(height:29).contentShape(Rectangle())
                .background(Color.accentColor.opacity(reader.scope == id ? 0.14 : 0),in:RoundedRectangle(cornerRadius:6))
        }.buttonStyle(.plain)
        .overlay {
            if highlight.target == id { RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2).allowsHitTesting(false) }
        }
        .dropDestination(for: SidebarItem.self) { items, _ in drop(items, into: id) }
            isTargeted: { target(id, active: $0 && id != "recent") }
    }
    func groupRow(_ group:Shelf) -> some View {
        filter(group.id,group.name,reader.scope == group.id ? "folder.fill" : "folder",group.members.count)
            .contextMenu {
                Button("重命名分组…") { reader.editShelf(group) }
                Button("删除分组…",role:.destructive) { reader.deleteShelf(group) }
            }
    }
    func paperRow(_ item:Paper) -> some View {
        let starred = reader.organizer.stars.contains(item.id)
        return HStack(alignment:.top,spacing:8) {
            Image(systemName:"doc.richtext").foregroundStyle(.secondary).padding(.top,2)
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
            Button("论文信息…") { reader.openInfo(item) }
            Divider()
            Button(starred ? "取消收藏" : "收藏") { reader.star(item.id) }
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
        VStack(spacing:0) {
            VStack(spacing:2) {
                filter("all","全部论文","books.vertical",reader.papers.count)
                filter("recent","最近阅读","clock",reader.browser.recent.count)
                filter("stars","我的收藏","star.fill",reader.organizer.stars.count)
                filter("knowledge","知识库","books.vertical.fill",reader.indexedIDs.count)
                filter("loose","未分组","tray",reader.papers.filter { reader.matches($0.id,"loose") }.count)
                HStack {
                    Text("分组").font(.subheadline.bold()).foregroundStyle(.secondary)
                    Spacer()
                    Button { reader.editShelf() } label: { Image(systemName:"folder.badge.plus") }
                        .buttonStyle(.plain).help("新建分组").keyboardShortcut("n",modifiers:[.command,.shift])
                }.padding(.horizontal,9).padding(.top,12).padding(.bottom,4)
                if reader.organizer.groups.isEmpty {
                    Button("新建第一个分组…") { reader.editShelf() }.buttonStyle(.link).padding(.vertical,5)
                } else {
                    ScrollView {
                        VStack(spacing:1) {
                            ForEach(reader.organizer.groups) { group in groupRow(group) }
                        }
                    }.frame(height:min(150,CGFloat(reader.organizer.groups.count)*30))
                }
            }.padding(10)
            Divider()
            VStack(spacing: 0) {
                let items = results
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索论文…",text:$reader.search).textFieldStyle(.plain)
                        .help("在当前分组搜索标题、作者、年份、刊会、DOI、arXiv 或文件名")
                    if !reader.search.isEmpty {
                        Button { reader.search = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                    }
                    if let id=reader.current, !items.contains(where:{$0.id==id}) {
                        Button {reader.locateCurrent()} label:{Image(systemName:"scope")}
                            .buttonStyle(.plain).help("定位当前论文 ⌘L")
                    }
                    sortMenu
                }.padding(7).background(.quaternary,in:RoundedRectangle(cornerRadius:7)).padding(10)
                let selection = Binding<String?>(
                    get: { LibrarySelection.highlighted(reader.current, in:items) },
                    set: { id in
                        guard let id, id != reader.current, items.contains(where: { $0.id == id }) else { return }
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
                        Label(reader.search.isEmpty ? (reader.scope=="recent" ? "还没有阅读记录":"拖入 PDF 以导入") : "没有匹配的论文",
                              systemImage:reader.search.isEmpty ? "doc.badge.plus" : "magnifyingglass")
                            .foregroundStyle(.secondary).allowsHitTesting(false)
                    }
                }
                Divider()
                HStack {
                    Button { reader.choose() } label: { Label("导入 PDF",systemImage:"plus.circle") }.buttonStyle(.plain)
                    Spacer()
                    Text("\(items.count) 篇").font(.caption).foregroundStyle(.secondary)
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
