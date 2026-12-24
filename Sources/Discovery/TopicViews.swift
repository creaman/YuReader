import SwiftUI

struct TopicPresentation: ViewModifier {
    @ObservedObject var shelf: TopicShelf
    func body(content: Content) -> some View {
        content.sheet(item:$shelf.editor) { topic in
            TopicSheet(shelf:shelf,topic:topic)
        }
    }
}

struct DiscoveryRows: View {
    @EnvironmentObject private var reader: Reader
    @ObservedObject var shelf: TopicShelf
    @AppStorage("discovery.expanded") private var expanded = true

    private func selected(_ scope:TopicShelf.Scope) -> Bool {
        reader.discovering && shelf.scope == scope
    }

    var body: some View {
        VStack(alignment:.leading,spacing:2) {
            Text("发现").font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.leading,10)
            Button { reader.showDiscovery() } label: {
                HStack(spacing:8) {
                    Image(systemName:"magnifyingglass").font(.system(size:13)).foregroundStyle(Color.accentColor).frame(width:18)
                    Text("论文搜索")
                    Spacer()
                }.padding(.horizontal,10).frame(height:30).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .topicSelection(selected(.search))
            HStack(spacing:4) {
                Button { expanded.toggle() } label: {
                    Image(systemName:"dot.radiowaves.left.and.right")
                        .font(.system(size:13)).foregroundStyle(Color.accentColor)
                        .frame(width:18,height:28).contentShape(Rectangle())
                }.buttonStyle(.plain).help(expanded ? "收起关注主题":"展开关注主题").accessibilityLabel(expanded ? "收起关注主题":"展开关注主题")
                    .padding(.trailing,4).disabled(shelf.archive.topics.isEmpty)
                Button {
                    reader.showDiscovery(following:true)
                    shelf.choose(.following)
                } label: {
                    HStack(spacing:6) {
                        Text("我的关注").lineLimit(1)
                        if !expanded && !shelf.archive.topics.isEmpty { Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary) }
                        Spacer(minLength:0)
                    }.frame(height:30).contentShape(Rectangle())
                }.buttonStyle(.plain)
                UnreadBadge(count:shelf.count()).frame(minWidth:24,alignment:.trailing)
                Button { shelf.editor = ResearchTopic(name:"",field:.all,term:"") } label: {
                    DiscoveryIcon(symbol:"plus")
                }.buttonStyle(.plain).disabled(shelf.busy || shelf.blocked)
                    .help("添加关注").accessibilityLabel("添加关注")
            }.padding(.leading,10).padding(.trailing,10)
                .topicSelection(selected(.following) || (!expanded && shelf.current != nil && reader.discovering))
            if expanded {
                ForEach(shelf.archive.topics) { topic in
                    TopicRow(shelf:shelf,topic:topic)
                        .topicSelection(selected(.topic(topic.id)))
                }
            }
        }
    }
}

private extension View {
    func topicSelection(_ active:Bool) -> some View {
        background(active ? Color.accentColor.opacity(0.15) : Color.clear,in:RoundedRectangle(cornerRadius:7))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct UnreadBadge: View {
    let count:Int
    var body: some View {
        if count > 0 {
            Text(String(count)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .accessibilityLabel("\(count) 篇未读")
        }
    }
}

struct SidebarActions<Actions:View>: View {
    let name:String
    let hovered:Bool
    @ViewBuilder var actions:()->Actions
    var body:some View {
        Menu { actions() } label: {
            DiscoveryIcon(symbol:"ellipsis")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.secondary)
            .frame(width:24,height:28).opacity(hovered ? 1:0)
            .accessibilityLabel(name+"的操作")
    }
}

private struct TopicRow: View {
    private final class Hover:ObservableObject { @Published var active = false }
    @StateObject private var hover = Hover()
    @EnvironmentObject private var reader: Reader
    @ObservedObject var shelf:TopicShelf
    let topic:ResearchTopic

    @ViewBuilder private var actions: some View {
        Button("编辑关注…",systemImage:"pencil") { shelf.editor = topic }.disabled(shelf.busy)
        Button("刷新",systemImage:"arrow.clockwise") { shelf.refresh(topic:topic) }.disabled(shelf.busy)
        Button("全部标为已读",systemImage:"checkmark.circle") {
            shelf.mark(topic.papers)
        }.disabled(shelf.count(topic.id) == 0)
        Divider()
        Button("取消关注…",systemImage:"minus.circle",role:.destructive) {
            if AppDialog.confirm("取消关注「"+topic.name+"」？","将移除本地订阅和该主题的列表，已入库论文不受影响。",action:"取消关注") {
                shelf.remove(topic.id)
            }
        }.disabled(shelf.busy)
    }

    var body: some View {
        HStack(spacing:4) {
            Button {
                reader.showDiscovery(following:true)
                shelf.choose(.topic(topic.id))
            } label: {
                Text(topic.name).lineLimit(1).frame(maxWidth:.infinity,minHeight:28,alignment:.leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help(topic.name+" · "+topic.term)
            UnreadBadge(count:shelf.count(topic.id)).frame(minWidth:24,alignment:.trailing)
            SidebarActions(name:topic.name,hovered:hover.active) { actions }
        }.padding(.leading,46).padding(.trailing,10)
            .contentShape(Rectangle())
            .onHover { hover.active = $0 }
    }
}

struct TopicEditor: View {
    @EnvironmentObject private var reader: Reader
    @AppStorage("discovery.expanded") private var expanded = true
    @ObservedObject var shelf: TopicShelf
    @ObservedObject var draft: TopicDraft
    var body: some View {
        let existing = shelf.archive.topics.contains { $0.id == draft.topic.id }
        let issue = shelf.validate(draft.topic)
        HStack(alignment:.top,spacing:16) {
          Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:56,height:56)
          VStack(alignment:.leading,spacing:12) {
            Text(existing ? "编辑关注":"添加关注").font(.headline)
            Text("新建或更改检索条件后，将从 arXiv 获取最新论文。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)

            Form {
                TextField("名称",text:$draft.topic.name,prompt:Text("例如：语言模型"))
                Picker("检索范围",selection:$draft.topic.field) {
                    ForEach(SearchField.allCases,id:\.self) { Text($0.rawValue) }
                }
                TextField("检索词",text:$draft.topic.term,prompt:Text(draft.topic.field == .category ? "cs.CL":"例如：language model"))
            }.textFieldStyle(.roundedBorder)
            if let issue, !draft.topic.name.isEmpty && !draft.topic.term.isEmpty {
                Text(issue).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { shelf.editor = nil }.keyboardShortcut(.cancelAction)
                Button(existing ? "保存":"关注") {
                    if shelf.save(draft.topic) {
                        expanded = true
                        reader.showDiscovery(following:true)
                    }
                }
                    .keyboardShortcut(.defaultAction).disabled(issue != nil || shelf.busy)
            }
            .controlSize(.regular)
          }
        }.padding(22).frame(width:420)
    }
}

@MainActor final class TopicDraft: ObservableObject {
    @Published var topic: ResearchTopic
    init(_ topic: ResearchTopic) { self.topic = topic }
}

struct AddTopicButton: View {
    @ObservedObject var shelf: TopicShelf
    var body: some View {
        Button { shelf.editor = ResearchTopic(name:"",field:.all,term:"") } label: {
            Label("添加关注",systemImage:"plus")
        }.disabled(shelf.busy || shelf.blocked)
    }
}

struct TopicResults: View {
    private var more: DiscoveryMore? {
        guard shelf.canLoadMore && (!shelf.busy || shelf.appending) else { return nil }
        return DiscoveryMore(error:shelf.pageError,loading:shelf.appending) {
            if shelf.appending { shelf.cancel() } else { shelf.refresh(more:true) }
        }
    }
    @ObservedObject var shelf: TopicShelf
    private var refreshHint:String {
        let last = shelf.current?.refreshed ?? shelf.archive.topics.compactMap(\.refreshed).min()
        let action = shelf.current == nil ? "刷新全部主题":"刷新当前主题"
        return action + (last.map { " · 上次刷新 " + $0.formatted(date:.abbreviated,time:.shortened) } ?? "")
    }

    var body: some View {
        VStack(spacing:0) {
            DiscoveryListBar {
                Picker("阅读状态",selection:$shelf.unreadOnly) {
                    Text("全部").tag(false)
                    Text("未读").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:116)
                    .onChange(of:shelf.unreadOnly) { shelf.selected = nil }
                Spacer(minLength:0)
                HStack(spacing:2) {
                    Button {
                        if shelf.busy { shelf.cancel() } else { shelf.refresh() }
                    } label: {
                        ZStack {
                            if shelf.busy { ProgressView().controlSize(.small).allowsHitTesting(false) }
                            else { DiscoveryIcon(symbol:"arrow.clockwise") }
                        }.frame(width:24,height:28).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(shelf.blocked)
                        .help(shelf.busy ? shelf.progress+" · 点击停止":refreshHint)
                        .accessibilityLabel(shelf.busy ? "停止刷新":"刷新")
                    Menu {
                        Button("全部标为已读",systemImage:"checkmark.circle") {
                            shelf.mark(shelf.papers)
                            if shelf.unreadOnly { shelf.selected = nil }
                        }.disabled(shelf.count(shelf.current?.id) == 0)
                        Divider()
                        Picker("排序",selection:$shelf.sortByUpdate) {
                            Text("最新提交").tag(false)
                            Text("最近修订").tag(true)
                        }.pickerStyle(.inline)
                    } label: {
                        DiscoveryIcon(symbol:"ellipsis")
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.secondary)
                        .accessibilityLabel("更多操作")
                }
            }
            if shelf.visible.isEmpty {
                VStack(spacing:10) {
                    Image(systemName:shelf.unreadOnly ? "checkmark.circle":"tray").font(.title)
                    Text(shelf.busy ? (shelf.appending ? "正在加载":"正在刷新") : shelf.unreadOnly ? "已全部读完":"暂无论文")
                    if shelf.unreadOnly {
                        Button("查看全部") { shelf.unreadOnly = false }.buttonStyle(.link)
                    } else if !shelf.busy {
                        Text("可稍后刷新或调整检索词。").font(.caption)
                    }
                    if let more { more }
                }.foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                DiscoveryList(papers:shelf.visible,selected:$shelf.selected,updated:shelf.sortByUpdate,unread:{ !shelf.seen($0) },more:more)
                    .id(shelf.scope)
                    .onChange(of:shelf.selected) { if let paper = shelf.paper { shelf.mark([paper]) } }
            }
        }
    }
}

struct TopicSheet: View {
    @ObservedObject var shelf: TopicShelf
    @StateObject private var draft: TopicDraft
    init(shelf: TopicShelf, topic: ResearchTopic) {
        self.shelf = shelf
        _draft = StateObject(wrappedValue:TopicDraft(topic))
    }
    var body: some View { TopicEditor(shelf:shelf,draft:draft) }
}
