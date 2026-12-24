import SwiftUI

struct DiscoveryPage: View {
    @EnvironmentObject private var reader: Reader
    @Environment(\.openSettings) private var openSettings
    @ObservedObject var model: DiscoveryModel
    @ObservedObject var home: DiscoveryHome
    @ObservedObject var translations: AbstractTranslations
    @ObservedObject var shelf: TopicShelf
    private var searching: Bool { shelf.scope == .search }
    private var active: ArxivPaper? { searching ? (model.submitted == nil ? home.selected : model.paper) : shelf.paper }
    @FocusState private var focused: Bool

    var body: some View {
        content
        .onChange(of:shelf.focus) { focused = true }
        .onChange(of:shelf.scope) { focused = searching }
        .onChange(of:active, initial:true) { translations.display(reader.prefs,paper:active) }
        .onDisappear { shelf.cancel() }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if searching {
                searchBar.padding(.horizontal,14).padding(.vertical,12)
                Divider()
            }
            if !searching && !shelf.message.isEmpty {
                Text(shelf.message).foregroundStyle(.red).lineLimit(3).help(shelf.message)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(12)
            }
            if !searching && shelf.archive.topics.isEmpty {
                ContentUnavailableView {
                    Label("还没有关注主题",systemImage:"star")
                } description: {
                    Text("关注关键词、作者或 arXiv 分类，集中查看最新论文。")
                } actions: {
                    AddTopicButton(shelf:shelf).buttonStyle(.borderedProminent).controlSize(.large)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                DiscoveryColumns {
                    if searching { results } else { TopicResults(shelf:shelf) }
                } detail: {
                    if let paper = active {
                        VStack(spacing: 0) {
                            detail(paper)
                            Divider()
                            DiscoveryActions(transfer: reader.download, paper: paper, group: $model.destination)
                        }.id(paper.id)
                    } else if !searching {
                        ContentUnavailableView("最新论文",systemImage:"newspaper",description:Text("选择论文查看摘要，点击刷新获取最新提交。"))
                    } else {
                        ContentUnavailableView("发现论文", systemImage: "safari",
                            description: Text("输入英文关键词或 arXiv 链接，也可以用中文检索。\n按回车搜索，选择结果查看摘要。"))
                    }
                }
            }
            DownloadActivity(transfer: reader.download)
        }
        .frame(minWidth: 655, minHeight: 510)
        .onAppear { focused = searching && active == nil }
        .onDisappear { if !model.status.isEmpty { model.cancelSearch() } }
        .onChange(of: reader.prefs) { translations.display(reader.prefs,paper:active) }
    }

    private func ready() -> Bool {
        if reader.needsSetup(.reading) { openSettings(); return false }
        return true
    }
    private func submit() {
        guard model.status.isEmpty, !model.text.isEmpty else { return }
        if model.needsEnglish && model.keywords.isEmpty {
            if ready() { model.prepare(reader.prefs) }
        } else {
            model.search(ArxivQuery(text: model.effectiveText, field: model.field, order: model.order))
        }
    }
    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Picker("范围", selection: $model.field) {
                    ForEach(SearchField.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().frame(width: 90)
                TextField("关键词、作者、arXiv ID 或链接", text: $model.input)
                    .textFieldStyle(.roundedBorder).focused($focused).onSubmit(submit)
                if !model.input.isEmpty {
                    Button { model.input = ""; focused = true } label: { Image(systemName:"xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("清空并返回搜索首页")
                }
                Button("搜索", action: submit)
                    .buttonStyle(.borderedProminent).disabled(model.text.isEmpty || !model.status.isEmpty)
            }.controlSize(.large)
            if !model.status.isEmpty && model.results.isEmpty {
                HStack(spacing:6) {
                    ProgressView().controlSize(.mini)
                    Text(model.status).foregroundStyle(.secondary)
                    Button("取消") { model.cancelSearch() }.buttonStyle(.link)
                }.font(.caption).frame(height:16)
            } else if !model.keywords.isEmpty {
                Button { model.input = model.keywords; focused = true } label: {
                    Text("检索词 · " + model.keywords).lineLimit(1)
                }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).help("点击编辑英文检索词").frame(height:16)
            } else if model.needsEnglish {
                Text("由解读模型转换为英文后自动搜索 arXiv。").font(.caption).foregroundStyle(.secondary).frame(height:16)
            }
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.red).textSelection(.enabled).lineLimit(3) }
        }
    }
    private var more: DiscoveryMore? {
        guard model.next < model.total, var q = model.submitted, q.identifier == nil,
              q.text == model.effectiveText, q.field == model.field else { return nil }
        return DiscoveryMore(error:model.pageError,loading:!model.status.isEmpty) {
            if !model.status.isEmpty { model.cancelSearch() }
            else { q.start = model.next; model.search(q) }
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            DiscoveryListBar {
                Text(model.submitted == nil ? "arXiv" : "\(model.results.count) / \(model.total) 篇")
                    .foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if let q = model.submitted, q.identifier == nil {
                    Button { shelf.editor = ResearchTopic(name:String(q.text.prefix(32)),field:q.field,term:q.text) }
                    label: { DiscoveryIcon(symbol:"star") }.buttonStyle(.plain).help("关注此搜索").disabled(shelf.busy || shelf.blocked)
                }
                Picker("排序", selection: $model.order) {
                    ForEach(ArxivOrder.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().fixedSize().disabled(model.submitted?.identifier != nil && model.submitted?.text == model.effectiveText)
                .onChange(of: model.order) {
                    if var q = model.submitted, q.text == model.effectiveText, q.field == model.field {
                        q.order = model.order
                        model.search(q)
                    }
                }
            }
            if model.results.isEmpty {
                if model.submitted == nil {
                    DiscoverySuggestions(home:home,shelf:shelf) { entry in
                        model.input = entry.text
                        model.field = entry.field
                        model.keywords = entry.keywords
                        submit()
                    }
                } else if model.status.isEmpty && model.error.isEmpty {
                    Text("未找到论文，请尝试其他关键词。").padding().foregroundStyle(.secondary)
                }
                if model.submitted != nil { Spacer() }
            } else {
                DiscoveryList(papers:model.results,selected:$model.selected,updated:model.order == .updated,more:more)
            }
        }
    }

    private var translationAction: String {
        if translations.translation.isEmpty {
            return translations.translationError.isEmpty ? "翻译摘要" : "重试翻译"
        }
        return translations.expanded ? "收起译文" : "显示译文"
    }

    private func detail(_ paper: ArxivPaper) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Text(paper.category.isEmpty && paper.updated.isEmpty ? "Hugging Face · Daily Papers" : paper.category).font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor)
                    Spacer()
                    if !searching {
                        Button(shelf.seen(paper) ? "标为未读":"标为已读") { shelf.mark([paper],read:!shelf.seen(paper)) }.buttonStyle(.link)
                    }
                    if !paper.category.isEmpty && !shelf.archive.topics.contains(where:{ $0.field == .category && $0.term == paper.category }) {
                        Button { shelf.editor = ResearchTopic(name:paper.category,field:.category,term:paper.category) }
                        label: { Label("关注分类",systemImage:"plus") }.buttonStyle(.link).disabled(shelf.busy || shelf.blocked)
                    }
                }
                Text(paper.title).font(.system(size: 24, weight: .semibold)).textSelection(.enabled)
                Text(paper.authors.joined(separator: ", ")).foregroundStyle(.secondary).textSelection(.enabled)
                if !paper.published.isEmpty {
                    Text("首次提交 " + paper.published + (paper.updated.isEmpty ? "" : "    更新 " + paper.updated))
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let url = IdentifierKind.arxiv.url(paper.id) {
                    Link("arXiv:\(paper.id) ↗", destination: url).help("在浏览器打开 arXiv 原始页面")
                }
                Divider()
                HStack {
                    Text("摘要").font(.title3.bold())
                    Spacer()
                    if translations.translating {
                        ProgressView().controlSize(.small)
                        Button("取消") { translations.cancel() }
                    } else {
                        Button(translationAction) {
                            if !translations.translation.isEmpty { translations.expanded.toggle() }
                            else if ready() { translations.translate(reader.prefs,paper:paper) }
                        }.buttonStyle(.link)
                    }
                    if translations.translation.isEmpty { AbstractTranslationInfo() }
                }.frame(height:30)
                if !translations.translationError.isEmpty { Text(translations.translationError).foregroundStyle(.red).textSelection(.enabled) }
                let originals = paper.abstract.components(separatedBy:"\n\n")
                let translated = translations.translation.components(separatedBy:"\n\n").filter { !$0.isEmpty }
                ForEach(originals.indices,id:\.self) { i in
                    VStack(alignment:.leading,spacing:8) {
                        Text(originals[i])
                        if translations.expanded {
                            if originals.count == translated.count {
                                Text(translated[i]).foregroundStyle(.secondary)
                            } else if i == originals.count-1 {
                                Text(translations.translation).foregroundStyle(.secondary)
                            }
                        }
                    }.font(.system(size:16)).lineSpacing(6).textSelection(.enabled)
                }

            }.padding(26).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct AbstractTranslationInfo: View {
    private final class Presentation: ObservableObject { @Published var shown = false }
    @StateObject private var info = Presentation()
    private let explanation = "仅将这篇论文的摘要发送给已配置的解读模型，可能产生费用。"

    var body: some View {
        Button { info.shown.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(explanation)
        .accessibilityLabel("摘要翻译说明")
        .accessibilityHint(explanation)
        .popover(isPresented: $info.shown, arrowEdge: .bottom) {
            Text(explanation).frame(width: 220, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true).padding()
        }
    }
}
