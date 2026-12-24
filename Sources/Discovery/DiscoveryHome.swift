import SwiftUI

struct RecentSearch: Codable, Hashable {
    let text:String
    let field:SearchField
    let keywords:String
}

struct TrendingFeed: Codable {
    let fetched:Date
    let papers:[ArxivPaper]

    static func decode(_ data:Data) throws -> TrendingFeed {
        guard data.count <= 4_000_000, let rows = try JSONSerialization.jsonObject(with:data) as? [[String:Any]]
        else { throw ReaderError("热榜数据格式错误") }
        var seen = Set<String>()
        var papers = [ArxivPaper]()
        for row in rows {
            guard let paper = row["paper"] as? [String:Any],
                  let id = paper["id"] as? String, IdentifierKind.arxiv.value(id) == id,
                  let title = (paper["title"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines), !title.isEmpty,
                  let abstract = (paper["summary"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines), !abstract.isEmpty,
                  seen.insert(id).inserted else { continue }
            let authors = (paper["authors"] as? [[String:Any]])?.compactMap { $0["name"] as? String } ?? []
            let published = String((paper["publishedAt"] as? String ?? "").prefix(10))
            papers.append(ArxivPaper(id:id,title:title,abstract:abstract,category:"",published:published,updated:"",authors:authors))
            if papers.count == 10 { break }
        }
        guard !papers.isEmpty else { throw ReaderError("暂无可用的热榜数据") }
        return TrendingFeed(fetched:Date(),papers:papers)
    }

    static func fetch() async throws -> TrendingFeed {
        let url = URL(string:"https://huggingface.co/api/daily_papers?sort=trending&limit=10")!
        let session = URLSession(configuration:.ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data,response) = try await session.data(for:URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ReaderError("Hugging Face HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        return try decode(data)
    }
}

@MainActor final class DiscoveryHome: ObservableObject {
    private let file = Library.discoveryCache.appendingPathComponent("Trending.json")
    private let history = Library.root.appendingPathComponent("SearchHistory.json")
    @Published private(set) var recent:[RecentSearch] = []
    @Published private(set) var feed:TrendingFeed?
    @Published private(set) var loading = false
    @Published private(set) var failure = ""
    @Published private(set) var historyError = ""
    @Published var selected:ArxivPaper?
    private var task:Task<Void,Never>?
    private var lastAttempt:Date?

    init() {
        recent = Library.load(history,fallback:[])
        feed = Library.load(file,fallback:nil)
    }

    func record(_ entry:RecentSearch) {
        guard !entry.text.isEmpty, entry.text.count <= 420 else { return }
        let others = recent.filter { $0.field != entry.field || $0.text.caseInsensitiveCompare(entry.text) != .orderedSame }
        save([entry] + others.prefix(4))
    }

    func save(_ entries:[RecentSearch]) {
        do {
            if entries.isEmpty {
                if FileManager.default.fileExists(atPath:history.path) { try FileManager.default.removeItem(at:history) }
            } else { try Library.save(entries,to:history) }
            recent = entries
            historyError = ""
        } catch { historyError = error.localizedDescription }
    }

    func clearCache() {
        task?.cancel()
        task = nil
        feed = nil
        selected = nil
        lastAttempt = nil
        loading = false
        failure = ""
    }

    func refresh(manual:Bool = false, fetch:@escaping () async throws -> TrendingFeed = TrendingFeed.fetch) {
        guard !loading else { return }
        if !manual {
            if let date = feed?.fetched, Calendar.current.isDateInToday(date) { return }
            if let lastAttempt, Date().timeIntervalSince(lastAttempt) < 300 { return }
        }
        lastAttempt = Date()
        loading = true
        failure = ""
        task = Task {
            defer { if !Task.isCancelled { loading = false; task = nil } }
            do {
                let fresh = try await fetch()
                try Task.checkCancellation()
                feed = fresh
                try Library.save(fresh,to:file)
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

struct DiscoverySuggestions: View {
    @ObservedObject var home:DiscoveryHome
    @ObservedObject var shelf:TopicShelf
    let search:(RecentSearch)->Void
    private func heading(_ title:String) -> some View {
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if !home.recent.isEmpty {
                    HStack {
                        heading("最近搜索")
                        Spacer()
                        Button("清除") { home.save([]) }.font(.caption).buttonStyle(.link)
                    }
                    ForEach(home.recent,id:\.self) { entry in
                        Button { search(entry) } label: {
                            HStack {
                                Label(entry.text,systemImage:"clock").lineLimit(1)
                                Spacer()
                                if entry.field != .all { Text(entry.field.rawValue).font(.caption).foregroundStyle(.secondary) }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help(entry.text)
                    }
                    Divider()
                }
                if !home.historyError.isEmpty { Text(home.historyError).font(.caption).foregroundStyle(.red) }
                if !shelf.archive.topics.isEmpty {
                    heading("来自我的关注")
                    ForEach(shelf.archive.topics.prefix(4)) { topic in
                        Button { search(RecentSearch(text:topic.term,field:topic.field,keywords:"")) } label: {
                            Label(topic.name,systemImage:"star").lineLimit(1)
                        }.buttonStyle(.plain).help(topic.term)
                    }
                    Divider()
                }
                HStack {
                    heading("AI 热门论文")
                    Spacer()
                    if home.loading { ProgressView().controlSize(.small).frame(width:24,height:28) }
                    else {
                        Button { home.refresh(manual:true) } label: { DiscoveryIcon(symbol:"arrow.clockwise") }
                            .buttonStyle(.plain).help("刷新热门论文").accessibilityLabel("刷新热门论文")
                    }
                }
                if !home.failure.isEmpty {
                    Text(home.feed == nil ? "热榜暂不可用，点击刷新重试。" : "更新失败，保留上次结果。")
                        .font(.caption).foregroundStyle(.secondary).help(home.failure)
                }
                if let feed = home.feed {
                    ForEach(Array(feed.papers.enumerated()),id:\.element.id) { index, paper in
                        Button { home.selected = paper } label: {
                            HStack(alignment:.top,spacing:8) {
                                Text(String(format:"%02d",index+1)).font(.caption.monospacedDigit()).foregroundStyle(Color.accentColor)
                                Text(paper.title).lineLimit(3).multilineTextAlignment(.leading)
                            }.padding(6).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                                .background(home.selected?.id == paper.id ? Color.accentColor.opacity(0.13):Color.clear,in:RoundedRectangle(cornerRadius:7))
                        }.buttonStyle(.plain).help(paper.title)
                    }
                    Text("Hugging Face · "+feed.fetched.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                } else if !home.loading {
                    heading("搜索示例")
                    ForEach(["LoRA","Long context","梯度下降","1412.6980"],id:\.self) { word in
                        Button { search(RecentSearch(text:word,field:.all,keywords:"")) } label: {
                            Label(word,systemImage:"magnifyingglass")
                        }.buttonStyle(.link)
                    }
                }
            }.padding(.horizontal,16).padding(.vertical,12).frame(maxWidth:.infinity,alignment:.leading)
        }.onAppear { home.refresh() }
    }
}
