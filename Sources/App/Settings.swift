import SwiftUI

struct SettingsMenu<Content:View>:View {
    let title:String
    var value:String? = nil
    var icon:String? = nil
    @ViewBuilder let content: () -> Content

    var body:some View {
        Menu(content:content) {
            if let icon {
                Label(title,systemImage:icon)
            } else {
                Text(verbatim:value ?? "").lineLimit(1)
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible)
        .fixedSize(horizontal:value == nil,vertical:true).accessibilityLabel(Text(title))
        .accessibilityValue(Text(value ?? ""))
    }
}

struct SettingsChoice<Value:Hashable,Options:View>:View {
    let title:String
    let value:String
    @Binding var selection:Value
    @ViewBuilder let options: () -> Options

    var body:some View {
        LabeledContent(title) {
            SettingsMenu(title:title,value:value) {
                Picker(title,selection:$selection,content:options)
                    .labelsHidden().pickerStyle(.inline)
            }
        }
    }
}

private struct SettingsStepper:View {
    let title:String
    @Binding var value:Int
    let range:ClosedRange<Int>

    var body:some View {
        LabeledContent(title) {
            HStack(spacing:8) {
                Text(String(value)).monospacedDigit()
                Stepper(title,value:$value,in:range).labelsHidden()
            }.fixedSize()
        }
    }
}

final class Draft: ObservableObject {
    @Published var draft = Preferences()
    @Published var page: ModelSettings.Page = .services
    @Published var keys: [UUID:String] = [:]
    @Published var status = ""
    @Published var testing = false
    @Published var models:[UUID:[String]] = [:]
}
// Intercept only a pending edit. Preserve SwiftUI's window lifecycle delegate.
private struct PendingSettings: NSViewRepresentable {
    let confirm: () -> Bool
    final class Anchor: NSView, NSWindowDelegate {
        weak var previous: NSWindowDelegate?
        var confirm: (() -> Bool)?
        override func viewWillMove(toWindow next:NSWindow?) {
            if let window, window.delegate === self { window.delegate = previous }
            super.viewWillMove(toWindow:next)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.delegate !== self else { return }
            previous = window.delegate
            window.delegate = self
        }
        func windowShouldClose(_ sender:NSWindow) -> Bool {
            (previous?.windowShouldClose?(sender) ?? true) && (confirm?() ?? true)
        }
        override func responds(to selector:Selector!) -> Bool {
            super.responds(to:selector) || previous?.responds(to:selector) == true
        }
        override func forwardingTarget(for selector:Selector!) -> Any? {
            previous?.responds(to:selector) == true ? previous : super.forwardingTarget(for:selector)
        }
    }
    func makeNSView(context:Context) -> Anchor { Anchor() }
    func updateNSView(_ view:Anchor,context:Context) { view.confirm = confirm }
    static func dismantleNSView(_ view:Anchor,coordinator:()) {
        view.confirm = nil
        if let window = view.window, window.delegate === view { window.delegate = view.previous }
    }
}

struct ModelSettings: View {
    @EnvironmentObject var reader: Reader
    @StateObject private var form = Draft()
    @ObservedObject private var updater = UpdateChecker.shared

    private var dirty:Bool { form.draft != reader.prefs || !form.keys.isEmpty }

    private func confirmClose() -> Bool {
        guard dirty else { return true }
        let alert = AppDialog.make("保存模型配置的更改？", "未保存的服务、密钥和模型分配将被丢弃。")
        alert.addButton(withTitle:"保存").keyEquivalent = "\r"
        alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle:"不保存").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: save(); return !dirty
        case .alertThirdButtonReturn:
            form.draft = reader.prefs
            form.keys = [:]
            return true
        default: return false
        }
    }

    private func taskSetting<Value>(_ path:WritableKeyPath<Preferences,Value>, _ value:Value) {
        var saved = reader.prefs
        saved[keyPath:path] = value
        do {
            try Library.save(saved,to:Reader.prefsFile)
            reader.prefs = saved
            form.draft[keyPath:path] = value
            reader.queue.setLimit(saved.concurrency ?? 2)
            form.status = ""
        } catch {
            AppDialog.notify(error.localizedDescription, title:"无法保存设置")
        }
    }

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
            for role in Purpose.allCases where !form.draft.connections.isEmpty && (role != .vision || form.draft.vision) && (role != .embedding || form.draft.ragMode == .on) {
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

    private func refresh(_ id:UUID) {
        guard let service = form.draft.connection(id) else {return}
        form.testing=true
        form.status="正在获取模型列表…"
        Task {
            defer {form.testing=false}
            do {
                guard form.keys[id] != "" else {throw ReaderError("请填写密钥。")}
                let client=try Client(base:service.endpoint(),model:"",key:Vault.key(service,edits:form.keys),provider:service.provider)
                let models=try await client.availableModels()
                form.models[id]=models
                form.status="已获取 \(models.count) 个模型。"
            } catch {form.status=error.localizedDescription}
        }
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
                _ = try await client.send(role == .translating ? "将 Hello 翻译为中文" : (image == nil ? "只回复 OK" : "用一个词回答图片颜色"), image:image, limit:128)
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
                    SettingsChoice(title:"服务",value:form.draft.connection(spec.wrappedValue.connection)?.displayName ?? "",selection:Binding(get:{spec.wrappedValue.connection},set:{form.draft.assign(role,to:$0)})) {
                        ForEach(form.draft.connections) { service in Text(service.displayName).tag(service.id) }
                    }
                    let service=form.draft.connection(spec.wrappedValue.connection)
                    let choices = role == .embedding ? service?.provider.embeddings ?? [] : service?.provider.textModels ?? []
                    HStack(spacing:3) {
                        TextField("模型 ID", text:spec.model, prompt:Text(choices.first ?? "输入模型 ID"))
                        if let service {
                            SettingsMenu(title:"选择模型 ID") {
                                ForEach(choices,id:\.self) { model in Button(model) { spec.wrappedValue.model=model } }
                                if let list=form.models[service.id] {
                                    Menu("服务返回的模型") {
                                        ForEach(list,id:\.self) { model in Button(model) {spec.wrappedValue.model=model} }
                                    }
                                }
                                Divider()
                                Button("刷新可用模型") {refresh(service.id)}
                            }.help("选择推荐模型")
                        }
                    }
                    if role == .embedding && spec.wrappedValue.model.isEmpty {
                        Text("自动模式下留空使用本地关键词检索。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if role == .translating {
                    SettingsStepper(title:"每秒请求数",value:$form.draft.qps,range:1...16)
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
                List(selection:Binding<Page?>(get:{form.page},set:{ if let page = $0 { form.page = page } })) {
                    ForEach(Page.allCases,id:\.self) { item in
                        if item == .components || item == .about {
                            Divider().padding(.vertical,4).selectionDisabled()
                        }
                        HStack(spacing:9) {
                            Image(systemName:item.icon).font(.system(size:13,weight:.regular)).frame(width:18)
                            Text(item.rawValue).font(.body)
                        }
                        .frame(minHeight:32)
                        .tag(item)
                    }
                }.listStyle(.sidebar)
            }.padding(.top,16).frame(width: 176).background(.regularMaterial)
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text(form.page.rawValue).font(.title3.bold())
                    Spacer()
                    if dirty {
                        Text("模型配置尚未保存").font(.caption).foregroundStyle(.secondary)
                    } else if form.page == .chat || form.page == .tasks {
                        Text("更改即时生效").font(.caption).foregroundStyle(.secondary)
                    }
                }
                    .padding(.horizontal, 22).padding(.top, 18)
                if form.page == .roles && form.draft.connections.isEmpty {
                    ContentUnavailableView {
                        Label("尚未添加模型服务",systemImage:"cpu")
                    } description: {
                        Text("添加服务后即可为解读、翻译和检索选择模型。")
                            .multilineTextAlignment(.center)
                    } actions: {
                        Button("前往模型服务") { form.page = .services }
                    }
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.center)
                } else {
                    Form { sections }.formStyle(.grouped).id(form.page)
                }
                if form.page == .services || form.page == .roles || dirty {
                    Divider()
                    let statusHeight: CGFloat = 42
                    HStack(alignment:.center) {
                        if form.testing { ProgressView().controlSize(.small) }
                        ScrollView {
                            Text(verbatim:form.status).font(.callout).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth:.infinity,minHeight:statusHeight,alignment:.leading)
                        }
                        .frame(maxWidth:.infinity).frame(height:statusHeight)
                        .id(form.status)
                        Button("保存", action:save).keyboardShortcut(.defaultAction).disabled(!dirty)
                    }.padding(.horizontal,18).padding(.vertical,8)
                }
            }
        }.disabled(form.testing).frame(width: 780, height: 610)
        .background { if dirty { PendingSettings(confirm:confirmClose).frame(width:0,height:0) } }
        .onAppear { form.page = reader.modelSettingsPage ?? (updater.showAbout ? .about : .services); reader.modelSettingsPage = nil; updater.showAbout = false; form.draft = reader.prefs; form.models = [:]; form.keys = [:]; form.status = "" }
        .onChange(of:reader.modelSettingsPage) {
            if let page = reader.modelSettingsPage { form.page = page; reader.modelSettingsPage = nil }
        }
        .onChange(of:updater.showAbout) { if updater.showAbout { form.page = .about; updater.showAbout = false } }
        .onChange(of:form.draft.connections) { form.models.removeAll() }
        .onChange(of:form.draft.roles) { form.status = "" }
        .onDisappear { form.keys = [:] }
    }

    @ViewBuilder private var sections: some View {
        switch form.page {
        case .services:
            if form.draft.connections.isEmpty {
                Text("添加模型服务后，即可使用翻译、解读和问答。阅读 PDF 无需配置。")
                    .foregroundStyle(.secondary)
            }
            ForEach(form.draft.connections) { service in
                ServiceCard(form: form, service: service)
            }
            SettingsMenu(title:"添加服务",icon:"plus") {
                ForEach(ModelProvider.allCases,id:\.self) { provider in
                    Button(provider.title) {
                        form.draft.addService(provider)
                        form.status = ""
                    }
                }
            }
            if !form.draft.connections.isEmpty {
                Button("分配模型并测试连接…") { form.page = .roles }
                Text("在「模型分配」选择模型并测试连接。切换页面会保留草稿。")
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
                SettingsStepper(title:"最大并发任务数",value:Binding(
                    get:{ form.draft.concurrency ?? 2 },set:{ taskSetting(\.concurrency,$0) }
                ),range:1...6)
                Text("翻译和解读共用此上限。降低上限不会中断正在运行的任务。").font(.caption).foregroundStyle(.secondary)
            }
            Section("知识库与解读") {
                Picker("高级文档解析",selection:Binding(get:{ form.draft.parserMode },set:{ taskSetting(\.parsing,$0) })) {
                    ForEach(EngineMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Text("自动检查文字层、OCR 质量和复杂版面。需要时提示安装，首次运行可能另行下载权重。").font(.caption).foregroundStyle(.secondary)
                Picker("向量检索",selection:Binding(get:{ form.draft.ragMode },set:{ taskSetting(\.retrieval,$0) })) {
                    ForEach(EngineMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Text("加入知识库或生成解读时建立本地索引。自动模式向向量服务发送论文分块和问题，失败时使用关键词检索。关闭后仅做本地关键词检索。").font(.caption).foregroundStyle(.secondary)
                Toggle("速读重排证据",isOn:Binding(get:{form.draft.reorders(quick:true)},set:{taskSetting(\.quickRerank,$0)}))
                Toggle("精读重排证据",isOn:Binding(get:{form.draft.reorders(quick:false)},set:{taskSetting(\.deepRerank,$0)}))
                Text("由解读模型比较候选片段，额外消耗 Token。失败时保留本地排序。").font(.caption).foregroundStyle(.secondary)
            }
        case .chat:
            ChatSettings(chat:reader.chat)
        case .components:
            ComponentSettings()
        case .about:
            AboutReader(installationBlock: {
                if dirty { return "请先保存或撤销设置更改。" }
                if form.testing || reader.transferring || reader.download.active != nil || reader.download.saving ||
                    reader.importProgress != nil || reader.queue.count > 0 || !Components.shared.running.isEmpty ||
                    reader.chat.busy || reader.discovery.translations.hasPendingJobs || reader.discovery.shelf.busy {
                    return "请等待后台任务完成后再安装。"
                }
                if reader.infoDraft != nil { return "请先完成论文信息编辑。" }
                return nil
            })
        case .storage:
            StorageSettings(form: form)
        }
    }
}
