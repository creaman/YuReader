import SwiftUI

struct ArticleBar: View {
    @EnvironmentObject private var reader:Reader
    private var quick:Bool { reader.quickSelected }
    private var missing:Bool { reader.briefNotes.isEmpty || reader.deepNotes.isEmpty }

    var body: some View {
        HStack(spacing:8) {
            Menu {
                ForEach(reader.notes) { note in
                    Button {
                        reader.selectArticle(quick,section:note.id)
                    } label: {
                        if note.id == reader.readingSection {
                            Label(note.chapter,systemImage:"checkmark")
                        } else { Text(note.chapter) }
                    }
                }
                Divider()
                Button("放大文字") { reader.articleSize += 1 }.disabled(reader.articleSize >= 22)
                Button("缩小文字") { reader.articleSize -= 1 }.disabled(reader.articleSize <= 14)
                Button("恢复默认字号") { reader.articleSize=16 }.disabled(reader.articleSize == 16)
            } label: { Image(systemName:"list.bullet").frame(width:24,height:24) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("解读目录与字号").accessibilityLabel("解读目录与字号")
            Spacer(minLength:0)
            Picker("解读模式",selection:Binding(get:{quick},set:{ next in
                if next == quick {return}
                if missing { reader.confirmNewArticle(next ? .quick:.deep) }
                else { reader.selectArticle(next) }
            })) {
                Text(reader.briefNotes.isEmpty ? "生成速读…":"速读").tag(true)
                Text(reader.deepNotes.isEmpty ? "生成精读…":"精读").tag(false)
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:164)
            .disabled(missing && reader.activeStudy(reader.current) != nil)
            Spacer(minLength:0)
            Text("\(reader.readingSection+1) / \(reader.notes.count)")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
        }.padding(.horizontal,12).frame(height:40)
    }
}
