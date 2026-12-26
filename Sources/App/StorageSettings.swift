import SwiftUI

final class StorageState: ObservableObject {
    @Published var sizes: [URL: Int64] = [:]
    @Published var generation = 0
    @Published var message = ""
}

struct StorageSettings: View {
    @EnvironmentObject var reader: Reader
    @ObservedObject var form: Draft
    @ObservedObject private var components = Components.shared
    @ObservedObject private var updater = UpdateChecker.shared
    @StateObject var state = StorageState()

    var busy: Bool { updater.busy || reader.transferring || reader.download.active != nil || reader.importProgress != nil || reader.queue.count > 0 || !components.running.isEmpty }

    var body: some View {
        Section {
            HStack {
                Label("论文与解读 · \(reader.papers.count) 篇", systemImage: "books.vertical")
                Spacer()
                usage([Library.papers])
            }
            HStack {
                Label("应用缓存与日志", systemImage: "archivebox")
                Spacer()
                usage(Library.clearableStorage)
                Button("清理…", action: clearCache)
                    .disabled(busy || !Library.clearableStorage.contains { state.sizes[$0, default: 0] > 0 })
            }
        } header: { Text("本机存储") }
        .task(id: state.generation) {
            let result = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: ([Library.papers] + Library.clearableStorage).map { ($0, Library.diskSize($0)) })
            }.value
            guard !Task.isCancelled else { return }
            state.sizes = result
        }
        .onChange(of: busy) { if !busy { state.generation += 1 } }
        .onChange(of: reader.papers.count) { state.generation += 1 }
        Section("论文库备份") {
            HStack {
                Button("备份论文库…") { transfer(restore:false) }.disabled(reader.papers.isEmpty)
                Button("从备份恢复…") { transfer(restore:true) }
            }
            Text("保存论文、分组、收藏、译文、解读、批注、关注和已读状态。备份未加密，不含密钥、会话、阅读位置或知识库索引。")
                .font(.caption).foregroundStyle(.secondary)
        }.disabled(busy)
        Section {
            Button("恢复默认设置…") { reset() }
            Button("清除全部应用数据…", role: .destructive) { erase() }
        } header: { Text("重置") } footer: {
            if busy { Text("请先停止后台任务和组件安装。") }
        }.disabled(busy)
        if !state.message.isEmpty { Text(state.message).foregroundStyle(.secondary).textSelection(.enabled) }
    }

    private func confirm(_ title: String, _ detail: String, _ action: String) -> Bool {
        return AppDialog.confirm(title, detail, action:action) && !busy
    }

    private func trash(_ url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { try fm.trashItem(at: url, resultingItemURL: nil) }
    }

    @ViewBuilder private func usage(_ locations: [URL]) -> some View {
        if state.sizes.isEmpty {
            ProgressView().controlSize(.small)
        } else {
            let bytes = locations.reduce(Int64(0)) { $0 + state.sizes[$1, default: 0] }
            Text(bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                .foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func clearCache() {
        guard confirm("清理应用缓存与日志？", "更新安装包、安装缓存、热门论文缓存和诊断日志将移至废纸篓。保留论文、组件和模型。", "清理") else { return }
        do {
            reader.discovery.home.clearCache()
            updater.clearProgress()
            for url in Library.clearableStorage { try trash(url) }
            state.message = ""
        } catch { state.message = error.localizedDescription }
        for kind in EngineKind.allCases { components.measure(kind) }
        state.sizes = [:]
        state.generation += 1
    }

    private func reset() {
        guard confirm("恢复默认设置？", "清除已保存的服务、密钥及未保存的编辑，重置阅读布局、外观和任务设置。保留论文、阅读位置和已安装组件。", "恢复默认设置") else { return }
        do {
            try trash(Library.settings)
            reader.articleSize=16
            Library.resetPreferences()
            reader.prefs = Preferences()
            reader.queue.setLimit(2)
            form.draft = reader.prefs
            form.keys = [:]
            form.status = ""
            state.message = "已恢复默认设置。"
        } catch { state.message = error.localizedDescription }
    }

    private func erase() {
        guard !busy, !reader.chat.busy,
              confirm("清除全部应用数据？",
                      "论文库、译文、解读、批注、问答记录、设置、密钥、任务、组件和缓存都将清除。请先备份论文库。外部原始文件不受影响。",
                      "继续"),
              confirm("确认清除并退出？", "应用数据将移至废纸篓，YuReader 仍保留在本机。", "清除并退出"),
              !reader.chat.busy else { return }
        do {
            URLCache.shared.removeAllCachedResponses()
            for url in Library.cleanupTargets { try trash(url) }
            reader.current = nil
            UserDefaults.standard.removePersistentDomain(forName: Library.identifier)
            NSApp.terminate(nil)
        } catch {
            state.message = "部分操作未完成，请检查废纸篓。\(error.localizedDescription)"
        }
    }
}
