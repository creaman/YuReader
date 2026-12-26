import SwiftUI

struct PaperInfoView: View {
    @EnvironmentObject private var reader:Reader
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private final class FormState:ObservableObject {
        @Published var draft:InfoDraft
        @Published var message=""
        @Published var busy=false
        @Published var hint=""
        @Published var copied:IdentifierKind?
        var reset:Task<Void,Never>?
        init(_ draft:InfoDraft) { self.draft=draft }
    }
    @StateObject private var form:FormState

    init(draft:InfoDraft) { _form=StateObject(wrappedValue:FormState(draft)) }

    private func identifier(_ kind:IdentifierKind,_ text:Binding<String>,_ placeholder:String) -> some View {
        LabeledContent(kind.label) {
            HStack(spacing:10) {
                TextField(kind.label,text:text,prompt:Text(placeholder))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.plain)
                    .accessibilityLabel(kind.label)
                Button {
                    if kind.copy(text.wrappedValue,to:.general) {
                        form.reset?.cancel()
                        form.copied=kind
                        form.reset=Task {
                            try? await Task.sleep(for:.seconds(1.4))
                            if !Task.isCancelled {form.copied=nil}
                        }
                    }
                } label: {
                    Image(systemName:form.copied==kind ? "checkmark":"doc.on.doc").frame(width:16)
                }.help("复制 \(kind.label) 编号").accessibilityLabel("复制 \(kind.label)")
                    .disabled(kind.value(text.wrappedValue)==nil)
                Button {
                    if let url=kind.url(text.wrappedValue) {openURL(url)}
                } label: {Image(systemName:"arrow.up.right.square")}
                    .help("在浏览器中打开 \(kind.label)").accessibilityLabel("打开 \(kind.label)")
                    .disabled(kind.url(text.wrappedValue)==nil)
            }.buttonStyle(.borderless)
        }
    }

    var body:some View {
        VStack(spacing:0) {
            HStack {
                DialogHeading(title:"论文信息",detail:"共 \(form.draft.paper.pages) 页 · 修改仅保存在论文库中。")
                ReadingListButton(id:form.draft.paper.id)
            }.padding(.horizontal,22).padding(.top,22).padding(.bottom,14)
            Divider()
            Form {
                Section {
                    TextField("论文标题",text:$form.draft.title,axis:.vertical)
                        .labelsHidden().font(.title3.weight(.semibold)).lineLimit(1...4)
                    TextField("作者",text:$form.draft.authors,prompt:Text("姓名，以逗号分隔"),axis:.vertical)
                        .lineLimit(1...3)
                    TextField("发表年份",text:$form.draft.year,prompt:Text("例如 2026"))
                    TextField("期刊或会议",text:$form.draft.venue,prompt:Text("刊物或会议名称"))
                }
                Section {
                    identifier(.doi,$form.draft.doi,"例如 10.1234/example")
                    identifier(.arxiv,$form.draft.arxiv,"2401.00001")
                }
                Section("摘要") {
                    TextField("添加摘要",text:$form.draft.abstract,axis:.vertical)
                        .labelsHidden().lineLimit(3...5).multilineTextAlignment(.leading)
                }
                Section {
                    LabeledContent("原始文件名") {
                        Text(form.draft.original.originalFilename).lineLimit(2).truncationMode(.middle)
                            .textSelection(.enabled).help(form.draft.original.originalFilename)
                    }
                    LabeledContent("导入时间",value:form.draft.original.importedAt.formatted(date:.abbreviated,time:.shortened))
                }.foregroundStyle(.secondary)
            }.formStyle(.grouped).textFieldStyle(.plain).disabled(form.busy)
            Divider()
            HStack {
                Button("补全空项") {
                    form.busy=true
                    form.message=""
                    form.hint=""
                    Task { @MainActor in
                        defer {form.busy=false}
                        do {
                            let result=try await form.draft.extract()
                            let n=form.draft.supplement(from:result)
                            form.hint=n==0 ? "未找到新信息":"已补全 \(n) 项"
                        } catch {form.message=error.localizedDescription}
                    }
                }.disabled(form.busy).help("从本地 PDF 和解析缓存补充空项，保留已确认的信息")
                if form.busy { ProgressView().controlSize(.small) }
                if form.message.isEmpty {Text(form.hint).font(.caption).foregroundStyle(.secondary)}
                else {Text(form.message).font(.callout).foregroundStyle(.red).lineLimit(2)}

                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("完成") {
                    do {try reader.saveInfo(form.draft); dismiss()}
                    catch {form.message=error.localizedDescription}
                }.keyboardShortcut(.defaultAction).disabled(form.busy)
            }.controlSize(.large).buttonBorderShape(.capsule)
            .padding(.horizontal,22).padding(.vertical,16)
        }.frame(width:550,height:558)
        .background(Color(nsColor:.windowBackgroundColor))
        .onDisappear {form.reset?.cancel()}
    }
}
