import SwiftUI

struct ComponentSettings:View {
    @EnvironmentObject var reader:Reader
    @ObservedObject private var manager = Components.shared
    @AppStorage("componentSource") var source = "auto"

    var busy:Bool { reader.queue.count > 0 }
    func start(_ kind:EngineKind,offline:URL? = nil,models:Bool = false) {
        Task { try? await manager.install(kind,offline:offline,models:models) }
    }

    var body:some View {
        Section {
            Picker("下载源",selection:$source) {
                Text("国内优先").tag("auto")
                Text("国内源").tag("china")
                Text("国际源").tag("global")
            }.pickerStyle(.segmented).disabled(busy || !manager.running.isEmpty)
            Text("国内优先会先使用清华镜像和魔搭，失败时尝试 PyPI 和 Hugging Face。翻译分词表可能从境外下载，不受此设置限制。")
                .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(EngineKind.allCases,id:\.self) { kind in
            Section { row(kind) }
        }
    }

    @ViewBuilder func row(_ kind:EngineKind) -> some View {
        let installed = kind.executable != nil
        let active = manager.running[kind] != nil
        let ready = FileManager.default.fileExists(atPath:kind.modelMarker.path)
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Label(kind.title,systemImage:kind == .miner ? "doc.text.viewfinder" : "character.book.closed")
                    .fontWeight(.medium)
                Spacer()
                if active, let start=manager.started[kind] {
                    TimelineView(.periodic(from:start,by:1)) { context in
                        let elapsed=max(0,Int(context.date.timeIntervalSince(start)))
                        Text(String(format:"%d:%02d",elapsed/60,elapsed%60))
                            .monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    }
                    ProgressView().controlSize(.small)
                }
                Text(manager.running[kind]?.isCancelled == true ? "正在停止" : active ? (installed ? "核对资源中" : "安装中") : installed ? (ready ? "已就绪" : "组件已安装") : "未安装").foregroundStyle(.secondary)
            }
            Text(kind == .miner ? "识别扫描件和复杂版面。普通文字 PDF 可直接阅读。" : "生成保留版式的中文 PDF。仅在需要翻译时安装。")
                .font(.callout).foregroundStyle(.secondary)
            DisclosureGroup("组件信息") {
                Text(kind == .miner ? "MinerU 3.0.9" : "PDFMathTranslate-next 2.10.2 · BabelDOC 0.7.1")
                Text("许可和依赖清单见「帮助 → 开源许可与致谢」。")
            }.font(.caption).foregroundStyle(.secondary)
            if !installed && !active {
                Text("依赖包约 " + kind.size + "，不含模型和字体。").font(.caption).foregroundStyle(.secondary)
            }
            if installed && !ready && !active {
                Text("首次使用时将准备模型资源，也可提前下载。").font(.caption).foregroundStyle(.secondary)
            }
            if let status = manager.status[kind], !["正在停止","安装完成","模型准备完成"].contains(status) {
                Text(status).font(.caption).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
            HStack {
                if active {
                    DownloadStorage(kind:kind,models:installed)
                } else if installed || kind.cached {
                    Text("合计占用 " + (manager.usage[kind] ?? "…")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if active {
                    Button(manager.running[kind]?.isCancelled == true ? "停止中" : "停止") { manager.stop(kind) }
                        .disabled(manager.running[kind]?.isCancelled == true)
                } else {
                    if kind.cached {
                        Button("清理安装缓存") { manager.remove(kind,cache:true) }.disabled(busy)
                    }
                    if !installed && FileManager.default.fileExists(atPath:kind.home.path) {
                        Button("移除残留") { manager.remove(kind,cache:false) }.disabled(busy)
                    }
                    if installed {
                        Button("卸载") { manager.remove(kind,cache:false) }.disabled(busy)
                        Button(ready ? "核对模型" : "预下载模型") { start(kind,models:true) }.disabled(busy)
                    } else {
                        Button("离线导入…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.message = "选择包含全部锁定 wheel 的目录。"
                            if panel.runModal() == .OK, let url = panel.url { start(kind,offline:url) }
                        }
                        Button(kind.cached ? "继续安装" : "下载安装") { start(kind) }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }.onAppear { manager.measure(kind) }
    }
}

// Recount only the download directories while the settings row is visible.
// Traversing the entire Python environment would scan thousands of libraries.
private struct DownloadStorage:View {
    let kind:EngineKind
    let models:Bool
    @ObservedObject private var manager = Components.shared

    var body:some View {
        Text((models ? "资源缓存 " : "安装缓存 ") + (manager.downloadSize[kind] ?? "…"))
            .font(.caption).foregroundStyle(.secondary)
            .task(id:models) {
                let folders=models ? [".cache","hf"].map { kind.home.appendingPathComponent($0) } : [kind.wheels]
                while !Task.isCancelled {
                    let bytes=await Task.detached(priority:.utility) {
                        folders.reduce(Int64(0)) { $0 + Library.diskSize($1) }
                    }.value
                    guard !Task.isCancelled else {return}
                    manager.downloadSize[kind]=bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)
                    try? await Task.sleep(for:.seconds(4))
                }
            }
    }
}
