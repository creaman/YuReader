import SwiftUI

final class Draft: ObservableObject {
    @Published var draft = Preferences()
    @Published var page: ModelSettings.Page = .services
    @Published var keys: [UUID:String] = [:]
    @Published var status = ""
    @Published var testing = false
}
struct ModelSettings: View {
    @EnvironmentObject var reader: Reader
    @StateObject private var form = Draft()
    @ObservedObject private var updater = UpdateChecker.shared

    func save() {
        do {
            for (index, service) in form.draft.connections.enumerated() {
                guard !service.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    form.page = .services
                    throw ReaderError("请填写第 \(index + 1) 个服务的名称。")
                }
                do { _ = try service.endpoint() } catch {
                    form.page = .services
                    throw ReaderError("「\(service.displayName)」\(error.localizedDescription)")
                }
            }
            for role in Purpose.allCases where (role != .vision || form.draft.vision) && (role != .embedding || form.draft.ragMode == .on) {
                guard !form.draft.spec(role).model.trimmingCharacters(in: .whitespaces).isEmpty else {
                    form.page = .roles
                    throw ReaderError("请填写\(role.displayName)模型。")
                }
            }
            if form.draft.connections.contains(where:{ $0.sealedKey != nil && form.keys[$0.id] == "" }) {
                form.page = .services
                throw ReaderError("请输入新密钥，或取消修改以保留原密钥。")
            }
            let saved = try Vault.persist(form.draft,edits:form.keys,to:Reader.prefsFile)
            reader.prefs = saved
            reader.queue.setLimit(saved.concurrency ?? 2)
            form.draft = saved
            form.keys = [:]
            form.status = "已保存。"
        } catch { form.status = error.localizedDescription }
    }

    func check(_ role: Purpose) {
        form.testing = true
        form.status = "正在检查\(role.displayName)…"
        Task {
            defer { form.testing = false }
            do {
                if form.keys[form.draft.spec(role).connection] == "" {
                    throw ReaderError("请先填写 API Key。")
                }
                let client = try form.draft.resolve(role, edits: form.keys)
                if role == .embedding {
                    let vectors = try await client.embed(["连接测试"])
                    guard let vector = vectors.first, !vector.isEmpty else { throw ReaderError("未返回有效向量。") }
                    form.status = "向量服务已连接 · \(vector.count) 维"
                    return
                }
                var image: Data?
                if role == .vision {
                    let sample = NSImage(size: NSSize(width: 96, height: 96), flipped:false) { rect in
                        NSColor.blue.setFill()
                        rect.fill()
                        return true
                    }
                    if let data = sample.tiffRepresentation {
                        image = NSBitmapImageRep(data:data)?.representation(using:.jpeg, properties:[:])
                    }
                    guard image != nil else { throw ReaderError("无法生成测试图片。") }
                }
                _ = try await client.send(image == nil ? "只回复 OK" : "用一个词回答图片颜色", image:image, limit:64)
                form.status = "\(role.displayName) · \(client.model) 已连接"
            } catch { form.status = error.localizedDescription }
        }
    }

    func roleView(_ role: Purpose) -> some View {
        let spec = Binding<BindingSpec>(get: { form.draft.roles[role] ?? form.draft.spec(role) }, set: { form.draft.roles[role] = $0 })
        return Section(role.displayName) {
            if role == .vision { Toggle("发送页面图片，提取图表", isOn:$form.draft.vision) }
            if role != .vision || form.draft.vision {
                if role != .reading && role != .embedding { Toggle("沿用解读与问答模型", isOn:spec.follows) }
                if !spec.wrappedValue.follows {
                    Picker("服务", selection:spec.connection) {
                        ForEach(form.draft.connections) { service in Text(service.displayName).tag(service.id) }
                    }
                    TextField("模型 ID", text:spec.model, prompt: Text(role == .embedding ? "例如：qwen3.7-text-embedding" : "例如：qwen4-max"))
                }
                if role == .translating {
                    Stepper("每秒请求数  \(form.draft.qps)", value:$form.draft.qps, in:1...16)
                }
                HStack {
                    if spec.wrappedValue.follows {Text("沿用 " + form.draft.spec(role).model).foregroundStyle(.secondary)}
                    Spacer()
                    Button("测试连接") { check(role) }
                }
            }
        }
    }

    enum Page: String, CaseIterable {
        case services = "模型服务", roles = "模型分配", tasks = "解读与任务"
        case chat = "知识库与问答"
        case components = "组件管理", storage = "数据与存储", about = "关于"
        var icon: String {
            switch self {
            case .services: return "key"
            case .roles: return "cpu"
            case .tasks: return "text.book.closed"
            case .chat: return "bubble.left.and.bubble.right"
            case .components: return "shippingbox"
            case .storage: return "internaldrive"
            case .about: return "info.circle"
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                    VStack(alignment: .leading) {
                        Text("YuReader").font(.headline)
                        Text(["CFBundleShortVersionString","YuReaderChannel"].compactMap { Bundle.main.object(forInfoDictionaryKey:$0) as? String }.joined(separator:" "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.bottom, 14).padding(.leading, 6)
                ForEach(Page.allCases, id: \.self) { item in
                    if item == .components || item == .about { Divider().padding(.vertical, 6) }
                    Button { form.page = item } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.icon).frame(width: 20)
                            Text(item.rawValue)
                            Spacer()
                        }
                        .padding(9)
                        .foregroundStyle(form.page == item ? Color.white : Color.primary)
                        .background(form.page == item ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(14).frame(width: 176).background(.regularMaterial)
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text(form.page.rawValue).font(.title3.bold())
                    Spacer()
                    if form.draft != reader.prefs || !form.keys.isEmpty {
                        Text("模型或任务设置尚未保存").font(.caption).foregroundStyle(.secondary)
                    } else if form.page == .chat {
                        Text("更改即时生效").font(.caption).foregroundStyle(.secondary)
                    }
                }
                    .padding(.horizontal, 22).padding(.top, 18)
                Form { sections }.formStyle(.grouped).id(form.page)
                if form.page != .about && ((form.page != .chat && form.page != .storage && form.page != .components) || form.draft != reader.prefs || !form.keys.isEmpty) {
                    Divider()
                    HStack {
                        if form.testing { ProgressView().controlSize(.small) }
                        Text(form.status)
                            .font(.callout).foregroundStyle(.secondary).lineLimit(3)
                        Spacer()
                        Button("保存全局设置", action: save).keyboardShortcut(.defaultAction)
                    }.padding()
                }
            }
        }.disabled(form.testing).frame(width: 780, height: 610)
        .onAppear { form.page = updater.showAbout ? .about : .services; updater.showAbout = false; form.draft = reader.prefs; form.keys = [:]; form.status = "" }
        .onChange(of:updater.showAbout) { if updater.showAbout { form.page = .about; updater.showAbout = false } }
        .onChange(of:form.draft.roles) { form.status = "" }
        .onDisappear { form.keys = [:] }
    }

    @ViewBuilder private var sections: some View {
        switch form.page {
        case .services:
            ForEach(form.draft.connections) { service in
                ServiceCard(form: form, service: service)
            }
            Button {
                form.draft.connections.append(Connection(name: "", address: ""))
                form.status = ""
            } label: { Label("添加服务", systemImage: "plus") }
            Section {
                Button("分配模型并测试连接…") { form.page = .roles }
                Text("填写服务地址和密钥后，在「模型分配」选择模型。切换页面会保留草稿。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .roles:
            Text("测试仅发送示例。使用云端模型会发送论文内容并可能计费。详见「帮助 → 隐私与数据安全」。")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(Purpose.allCases) { role in
                if role != .embedding || form.draft.ragMode != .off { roleView(role) }
            }
        case .tasks:
            Section("后台任务") {
                Stepper("最大并发任务数  \(form.draft.concurrency ?? 2)",value:Binding(
                    get:{ form.draft.concurrency ?? 2 },set:{ form.draft.concurrency = $0 }
                ),in:1...6)
                Text("翻译和解读共用此上限。降低上限不会中断正在运行的任务。").font(.caption).foregroundStyle(.secondary)
            }
            Section("知识库与解读") {
                Picker("高级文档解析",selection:Binding(get:{ form.draft.parserMode },set:{ form.draft.parsing = $0 })) {
                    ForEach(EngineMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Text("自动检查文字层、OCR 质量和复杂版面。需要时提示安装，首次运行可能另行下载权重。").font(.caption).foregroundStyle(.secondary)
                Picker("向量检索",selection:Binding(get:{ form.draft.ragMode },set:{ form.draft.retrieval = $0 })) {
                    ForEach(EngineMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Text("加入知识库或生成解读时建立本地索引。自动模式向向量服务发送论文分块和问题，失败时使用关键词检索。关闭后仅做本地关键词检索。").font(.caption).foregroundStyle(.secondary)
                Toggle("速读重排证据",isOn:Binding(get:{form.draft.reorders(quick:true)},set:{form.draft.quickRerank=$0}))
                Toggle("精读重排证据",isOn:Binding(get:{form.draft.reorders(quick:false)},set:{form.draft.deepRerank=$0}))
                Text("由解读模型比较候选片段，额外消耗 Token。失败时保留本地排序。").font(.caption).foregroundStyle(.secondary)
            }
        case .chat:
            ChatSettings(chat:reader.chat)
        case .components:
            ComponentSettings()
        case .about:
            AboutReader()
        case .storage:
            StorageSettings(form: form)
        }
    }
}
