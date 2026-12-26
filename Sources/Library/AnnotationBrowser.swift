import SwiftUI

struct AnnotationBrowser: View {
    @EnvironmentObject private var reader: Reader
    @ObservedObject var catalog: AnnotationCatalog

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:6) {
                LibrarySearchField(text:$catalog.query, label:"搜索批注")
                    .help("搜索论文标题、摘录或备注")
                Button { catalog.showing.toggle() } label: {
                    Image(systemName:"line.3.horizontal.decrease")
                        .foregroundStyle(catalog.filter == MarkFilter() ? Color.primary : Color.accentColor)
                        .frame(width:20,height:24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("筛选批注").accessibilityLabel("筛选批注")
                .popover(isPresented:$catalog.showing,arrowEdge:.bottom) { filters }
            }.padding(10)
            ScrollView {
                LazyVStack(spacing:2) {
                    ForEach(catalog.results) { mark in
                        Button { reader.openMark(mark) } label: {
                            preview(mark).padding(.horizontal,8)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { actions(mark) }
                        .background(RoundedRectangle(cornerRadius:7).fill(
                            catalog.selected == mark.id && reader.current == mark.id.paper
                                ? Color.accentColor.opacity(0.14) : .clear))
                    }
                }.padding(.horizontal,8)
            }
            .id(catalog.query + String(describing:catalog.filter))
            .overlay {
                if catalog.results.isEmpty {
                    VStack(spacing:8) {
                        Text(catalog.count == 0 ? "还没有批注" : "没有匹配的批注")
                        if !catalog.query.isEmpty || catalog.filter != MarkFilter() {
                            Button("清除条件") { catalog.filter = MarkFilter(); catalog.query = "" }.buttonStyle(.link)
                        } else {
                            Text("在 PDF 中选中文字并高亮").font(.caption)
                        }
                    }.foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack {
                Text("最近修改")
                Spacer()
                Text("\(catalog.results.count) 条").monospacedDigit()
                ListExportButton(label:"导出筛选批注 · Markdown",disabled:catalog.results.isEmpty) {
                    guard reader.flushAnnotations() else {return}
                    reader.previewExport(WritingExport(content:.annotations(catalog.results,reader.papers),title:"YuReader - 批注"))
                }
            }.font(.caption).foregroundStyle(.secondary).padding(13)
        }
    }

    private func preview(_ mark: LibraryMark) -> some View {
        let row = mark.row
        return VStack(alignment:.leading,spacing:5) {
            HStack(spacing:6) {
                Circle().fill(Color(nsColor:row.entry.color.ink)).frame(width:8,height:8)
                    .accessibilityLabel(row.entry.color.name)
                Text(reader.papers.first(where:{ $0.id == mark.id.paper })?.title ?? "")
                    .font(.body.weight(.medium)).lineLimit(1)
            }
            Text(row.entry.text).lineLimit(2).multilineTextAlignment(.leading)
            if let note = row.entry.note, !note.isEmpty {
                Label(note,systemImage:"text.bubble").lineLimit(2).multilineTextAlignment(.leading)
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text(mark.archived ? "旧译文 · 第 \(row.page+1) 页" : row.label)
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical,6).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
    }

    @ViewBuilder private func actions(_ mark: LibraryMark) -> some View {
        if !mark.archived {
            Button(mark.row.entry.note == nil ? "添加备注…" : "编辑备注…") {
                if let row = reader.openMark(mark) { (mark.id.translated ? reader.second : reader.sourceView).highlights.editExisting(row.entry) }
            }
            Menu("高亮颜色") {
                ForEach(HighlightColor.allCases,id:\.self) { color in
                    Button(color.name) {
                        guard var entry = reader.openMark(mark)?.entry else {return}
                        entry.color = color
                        (mark.id.translated ? reader.second : reader.sourceView).highlights.replace(entry.id,with:entry)
                    }
                }
            }
            Button("询问 SideChat") {
                if let row = reader.openMark(mark) { reader.askAnnotation(row) }
            }
            Divider()
            Button("删除批注…",role:.destructive) {
                guard AppDialog.confirmAnnotationRemoval(),
                      let row = reader.openMark(mark) else {return}
                (mark.id.translated ? reader.second : reader.sourceView).highlights.replace(row.id,with:nil)
            }
        }
    }

    private var filters: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("筛选批注").font(.headline)
                Spacer()
                Text("\(catalog.results.count) 条").foregroundStyle(.secondary)
            }
            Picker("来源",selection:$catalog.filter.translated) {
                Text("全部").tag(Bool?.none)
                Text("原文").tag(Optional(false))
                Text("译文").tag(Optional(true))
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                Text("高亮颜色").foregroundStyle(.secondary)
                Spacer()
                ForEach(HighlightColor.allCases,id:\.self) { color in
                    Button {
                        catalog.filter.color = catalog.filter.color == color ? nil : color
                    } label: {
                        Circle().fill(Color(nsColor:color.ink)).frame(width:19,height:19)
                            .overlay {
                                if catalog.filter.color == color {
                                    Image(systemName:"checkmark").font(.caption.bold()).foregroundStyle(.black)
                                }
                            }
                    }.buttonStyle(.plain).help(color.name).accessibilityLabel(color.name)
                }
            }
            Toggle("仅含备注",isOn:$catalog.filter.notesOnly).toggleStyle(.checkbox)
            Divider()
            HStack {
                Button("清除筛选") { catalog.filter = MarkFilter() }.buttonStyle(.link)
                    .disabled(catalog.filter == MarkFilter())
                Spacer()
                Button("完成") { catalog.showing = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width:240)
    }
}
