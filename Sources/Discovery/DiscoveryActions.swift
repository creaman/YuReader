import SwiftUI

struct DiscoveryActions: View {
    @EnvironmentObject private var reader: Reader
    @ObservedObject var transfer: PaperTransfer
    let paper: ArxivPaper
    @Binding var group: String

    private func open(_ existing: Paper) {
        reader.select(existing.id)
    }

    private func begin(_ match: DiscoveryMatch?, later: Bool = false) {
        if let match, !match.exact {
            guard AppDialog.confirm("另存为独立论文？",
                "\(match.reason) · 将下载 \(paper.id)，保留已有 PDF、批注、译文和解读。",
                subtitle:"《\(match.paper.title)》", action: "另存版本", destructive: false) else { return }
        }
        transfer.start(paper, group: group, reader: reader, confirmed: match?.paper.id, saveForLater: later)
    }

    var body: some View {
        let match = reader.match(paper)
        let failed = transfer.failure?.0 == paper.id
        VStack(alignment: .leading, spacing: 9) {
            if failed, let message = transfer.failure?.1 {
                Text(message).foregroundStyle(.red).font(.callout).textSelection(.enabled)
            }
            if let match, !match.exact {
                HStack {
                    Label(match.reason, systemImage: "doc.on.doc")
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button("查看已有论文") { open(match.paper) }.buttonStyle(.link)
                }
            }
            HStack(spacing: 10) {
                if let existing = match, existing.exact {
                    Label("已在论文库", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Menu {
                        ForEach(reader.organizer.groups) { shelf in
                            Button(shelf.name) { reader.include(existing.paper.id, in: shelf.id) }
                                .disabled(shelf.members.contains(existing.paper.id))
                        }
                        Divider()
                        Button("新建分组…") { reader.editShelf(paper: existing.paper.id) }
                    } label: { Image(systemName: "folder.badge.plus") }
                    .fixedSize().help("加入分组")
                    Spacer()
                    ReadingListButton(id: existing.paper.id)
                    Button("打开阅读") { open(existing.paper) }.buttonStyle(.borderedProminent)
                } else {
                    Picker("保存到", selection: $group) {
                        Text("全部论文").tag("all")
                        ForEach(reader.organizer.groups) { Text($0.name).tag($0.id) }
                    }.frame(maxWidth: 180)
                    Spacer()
                    Button { begin(match, later: true) } label: { Image(systemName:"bookmark") }
                        .buttonStyle(.plain).help("下载到所选位置并加入稍后阅读").accessibilityLabel("加入稍后阅读")
                        .disabled(transfer.active != nil)
                    Button { begin(match) } label: {
                        Label(match != nil ? "另存版本…" : failed ? "重新下载" : "加入论文库",
                              systemImage: "arrow.down.circle")
                    }.buttonStyle(.borderedProminent).disabled(transfer.active != nil)
                }
            }.controlSize(.large)
        }
        .padding(16)
        .onChange(of: reader.organizer.groups.map(\.id)) {
            if !reader.organizer.groups.contains(where: { $0.id == group }) { group = "all" }
        }
    }
}

struct DownloadActivity: View {
    @ObservedObject var transfer: PaperTransfer
    var body: some View {
        if let paper = transfer.active {
            Divider()
            HStack {
                ProgressView().controlSize(.small)
                Text(transfer.saving ? "正在入库" : "正在下载")
                Text(paper.title).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if !transfer.saving { Button("取消") { transfer.cancel() } }
            }.padding(12)
        }
    }
}
