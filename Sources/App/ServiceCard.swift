import SwiftUI

struct ServiceCard: View {
    @EnvironmentObject private var reader: Reader
    @ObservedObject var form: Draft
    let service: Connection

    private var assigned: [Purpose] {
        Purpose.allCases.filter {
            ($0 != .vision || form.draft.vision) && ($0 != .embedding || form.draft.ragMode != .off)
                && form.draft.spec($0).connection == service.id
        }
    }

    private var stored: Data? {
        reader.prefs.connections.first { $0.id == service.id &&  $0.provider == service.provider && $0.address == service.address }?.sealedKey
    }

    private func updateAddress(_ value: String) {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = service.id
        guard let current = form.draft.connection(id), address != current.address else { return }
        let hadKey = current.sealedKey != nil || form.keys[id]?.isEmpty == false
        let saved = reader.prefs.connection(id)
        let restored = saved?.provider == current.provider && saved?.address == address ? saved?.sealedKey : nil
        form.keys[id] = nil
        form.models[id] = nil
        form.draft.updateConnection(id) {
            $0.address = address
            $0.sealedKey = restored
        }
        form.status = hadKey && restored == nil ? "地址已更改，请重新输入密钥。" : ""
    }

    private func remove() {
        let id = service.id
        let next = form.draft.connections.first(where: { $0.id != id })
        if !assigned.isEmpty || service.sealedKey != nil || form.keys[id]?.isEmpty == false {
            let detail: String
            if let next {
                detail = assigned.isEmpty ? "保存设置后将清除此服务的本地密钥。" :
                "保存后，\(assigned.map(\.displayName).joined(separator: "、"))将改用「\(next.displayName)」，同时清除此服务的本地密钥。"
            } else {
                detail = "保存后将清除此服务的本地密钥和模型分配。"
            }
            guard AppDialog.confirm("移除这个模型服务吗？", detail, subtitle:"「\(service.displayName)」", action:"移除") else { return }
        }
        guard form.draft.removeConnection(id, replacingWith: next?.id) else { return }
        form.keys[id] = nil
        form.models[id] = nil
        form.status = "保存后移除服务。"
    }

    var body: some View {
        Section {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.displayName).font(.headline).lineLimit(1)
                    Text(assigned.isEmpty ? "未分配" : assigned.map(\.displayName).joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("移除服务", systemImage: "trash", role: .destructive, action: remove)
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("移除此服务")
            }.padding(.vertical, 5)
            SettingsChoice(title:"供应商",value:service.provider.title,selection:Binding(get:{service.provider},set:{ provider in
                guard service.provider != provider else {return}
                if service.sealedKey != nil || form.keys[service.id]?.isEmpty == false {
                    guard AppDialog.confirm("切换供应商？",
                        "将重置接口地址和关联模型，清除该服务的密钥。保存后生效。",
                        action:"切换") else {return}
                }
                form.keys[service.id]=nil
                form.models[service.id]=nil
                form.draft.changeProvider(service.id,to:provider)
                form.status="请核对模型分配并填写密钥。"
            })) {
                ForEach(ModelProvider.allCases,id:\.self) { Text($0.title).tag($0) }
            }
            field("服务名称") {
                TextField("", text: Binding(
                    get: { form.draft.connection(service.id)?.name ?? service.name },
                    set: { name in form.draft.updateConnection(service.id) { $0.name = name } }
                ))
                    .fieldHint("输入服务名称", empty: service.name.isEmpty, label: "服务名称")
                    .onChange(of: service.name) { form.status = "" }
            }
            field("接口地址") {
                HStack(spacing: 8) {
                    TextField("", text: Binding(get: { form.draft.connection(service.id)?.address ?? service.address }, set: updateAddress))
                        .fieldHint("https://api.example.com/v1", empty: service.address.isEmpty, label: "接口地址")
                        .autocorrectionDisabled()
                        .help(service.address.isEmpty ? "填写 OpenAI 兼容的 Base URL" : service.address)
                    if !service.provider.address.isEmpty && service.address != service.provider.address {
                        Button("恢复默认地址",systemImage:"arrow.counterclockwise") {
                            updateAddress(service.provider.address)
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).fixedSize().help("恢复默认地址")
                    }
                }
            }
            field("API Key") { credential }
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 70, alignment: .leading)
            content().labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .trailing)
        }.padding(.vertical, 3)
    }

    @ViewBuilder private var credential: some View {
        let id = service.id
        let saved = service.sealedKey != nil
        HStack {
            if saved && form.keys[id] == nil {
                Label("已加密保存", systemImage: "lock.fill").foregroundStyle(.secondary)
                Spacer()
                Button("修改") { form.models[id] = nil; form.keys[id] = ""; form.status = "" }
                Button("清除", role: .destructive) {
                    form.draft.updateConnection(id) { $0.sealedKey = nil }
                    form.models[id] = nil
                    form.status = "保存后清除密钥。"
                }
            } else if !saved && stored != nil && form.keys[id] == nil {
                Text("待清除").foregroundStyle(.orange)
                Spacer()
                Button("撤销") {
                    let key = stored
                    form.draft.updateConnection(id) { $0.sealedKey = key }
                    form.status = ""
                }
            } else {
                SecureField("", text: Binding(
                    get: { form.keys[id] ?? "" },
                    set: { value in
                        guard form.draft.connection(id)?.address == service.address else { return }
                        form.models[id] = nil
                        form.keys[id] = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        form.status = ""
                    }
                ))
                .fieldHint(saved ? "输入新密钥" : "输入密钥", empty: form.keys[id, default: ""].isEmpty, label: "API Key")
                if saved {
                    Button("取消") { form.keys[id] = nil; form.status = "" }
                }
            }
        }
    }
}

// Native prompts can ignore trailing alignment in a macOS grouped form.
private extension View {
    func fieldHint(_ hint: String, empty: Bool, label: String) -> some View {
        self.frame(maxWidth: .infinity, alignment: .trailing)
            .overlay(alignment: .trailing) {
                if empty {
                    Text(hint).foregroundStyle(Color(nsColor: .placeholderTextColor))
                        .lineLimit(1).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .accessibilityLabel(Text(label))
            .accessibilityHint(Text(hint))
    }
}
