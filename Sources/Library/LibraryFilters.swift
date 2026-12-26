import SwiftUI

enum ContentFlag: String, CaseIterable {
    case translated = "已翻译", quick = "有速读", deep = "有精读", annotated = "有批注"

    // Read once per paper, then refresh only on writes. Filtering never scans the disk.
    static func read(_ paper: Paper, annotated: Bool) -> Set<Self> {
        let fm = FileManager.default
        var flags = Set<Self>()
        if paper.translated { flags.insert(.translated) }
        if fm.fileExists(atPath: paper.brief.path) { flags.insert(.quick) }
        if fm.fileExists(atPath: paper.notes.path) { flags.insert(.deep) }
        if annotated { flags.insert(.annotated) }
        return flags
    }
}

struct LibraryFilters: Equatable {
    var unread: Bool?
    var year: Int?
    var starred = false
    var later = false
    var indexed = false
    var content = Set<ContentFlag>()
    var isEmpty: Bool { self == Self() }

    func accepts(_ id: String, year value: Int?, organizer: Organizer, saved: Bool,
                 indexed available: Bool, content flags: Set<ContentFlag>) -> Bool {
        if let unread, unread != (organizer.unread?.contains(id) == true) { return false }
        if let year, year != value { return false }
        return (!starred || organizer.stars.contains(id)) && (!later || saved)
            && (!indexed || available) && content.isSubset(of: flags)
    }
}

struct ReadingListButton: View {
    @EnvironmentObject private var reader: Reader
    let id: String

    var body: some View {
        let saved = reader.matches(id, "later")
        let label = saved ? "移出稍后阅读" : "加入稍后阅读"
        Button {
            reader.include(id, in: "later", remove: saved)
        } label: {
            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                .foregroundStyle(saved ? Color.orange : Color.secondary)
                .frame(width: 20, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

struct LibraryFilterButton: View {
    @EnvironmentObject private var reader: Reader
    @StateObject private var panel = Presentation()
    private final class Presentation: ObservableObject { @Published var showing = false }

    var body: some View {
        let active = !reader.filters.isEmpty
        Button { panel.showing.toggle() } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(width: 20, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(active ? "已应用筛选" : "筛选论文").accessibilityLabel("筛选论文")
        .popover(isPresented: $panel.showing, arrowEdge: .bottom) {
            LibraryFilterPanel()
        }
    }
}

struct LibraryFilterPanel: View {
    @EnvironmentObject private var reader: Reader
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("筛选论文").font(.headline)
                Spacer()
                Text("\(reader.libraryResults.count) 篇").monospacedDigit().foregroundStyle(.secondary)
            }
            Picker("阅读状态", selection: $reader.filters.unread) {
                Text("全部").tag(Bool?.none)
                Text("未读").tag(Bool?.some(true))
                Text("已读").tag(Bool?.some(false))
            }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity)
            Divider()
            Toggle("已收藏", isOn: $reader.filters.starred)
            Toggle("稍后阅读", isOn: $reader.filters.later)
            Divider()
            ForEach(ContentFlag.allCases, id: \.self) { flag in
                Toggle(flag.rawValue, isOn: Binding(get: { reader.filters.content.contains(flag) }, set: { enabled in
                    if enabled { reader.filters.content.insert(flag) }
                    else { reader.filters.content.remove(flag) }
                }))
            }
            Toggle("已加入知识库", isOn: $reader.filters.indexed)
            Divider()
            Picker("发表年份", selection: $reader.filters.year) {
                Text("全部年份").tag(Int?.none)
                ForEach(Set(reader.summaries.values.compactMap(\.year)).sorted(by: >), id: \.self) { year in
                    Text(String(year)).tag(Optional(year))
                }
            }
            HStack {
                Button("清除筛选") { reader.filters = LibraryFilters() }.buttonStyle(.link)
                    .disabled(reader.filters.isEmpty)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .toggleStyle(.checkbox).padding(16).frame(width: 244)
    }
}
