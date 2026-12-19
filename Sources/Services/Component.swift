import SwiftUI

enum EngineKind:String,CaseIterable {
    case translate = "Translate", miner = "MinerU"
    var title:String { self == .miner ? "高级文档解析" : "PDF 全文翻译" }
    static var source:String { UserDefaults.standard.string(forKey:"componentSource") ?? "auto" }
    var home:URL { Library.engines.appendingPathComponent(rawValue) }
    var manifest:URL { Bundle.main.resourceURL!.appendingPathComponent(rawValue+".json") }
    var version:String { Bundle.main.object(forInfoDictionaryKey:rawValue+"Lock") as? String ?? "missing" }
    var wheels:URL { Library.downloads.appendingPathComponent(rawValue) }
    var executable:URL? {
        let path = home.appendingPathComponent(version + "/bin/python3.12")
        return version.count == 64 && FileManager.default.isExecutableFile(atPath:path.path) ? path : nil
    }
    var size:String {
        struct File:Decodable { let size:Int64 }
        let files:[File] = Library.load(manifest,fallback:[])
        return ByteCountFormatter.string(fromByteCount:files.reduce(0){$0+$1.size},countStyle:.file)
    }
    var modelMarker:URL { marker(source:Self.source) }
    func marker(source:String) -> URL { home.appendingPathComponent("prepared-"+version+"-"+source) }
    var cached:Bool {
        guard let files = try? FileManager.default.contentsOfDirectory(at:wheels,includingPropertiesForKeys:nil,options:.skipsHiddenFiles) else {return false}
        return files.contains { $0.pathExtension == "whl" || $0.pathExtension == "part" }
    }
    func acquireLock() throws -> Int32 {
        // Serialize staging and recovery even across simultaneous app launches.
        let fd=open(home.appendingPathComponent(".install.lock").path,O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK,0o600)
        guard fd >= 0 else { throw ReaderError("无法锁定组件目录，请检查写入权限或等待其他安装完成。") }
        return fd
    }

    func prepare(id:UUID,offline:URL?,models:Bool,report:@escaping (String)->Void) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:home,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd=try acquireLock()
        defer { close(fd) }
        // Staging directories are disposable. Partial downloads live in Caches.
        for url in try fm.contentsOfDirectory(at:home,includingPropertiesForKeys:nil) {
            let name=url.lastPathComponent
            if name.hasPrefix("stage-"), UUID(uuidString:String(name.dropFirst(6))) != nil {
                try fm.removeItem(at:url)
            }
        }
        try Task.checkCancellation()
        if executable == nil {
            if let offline,
               (try offline.resourceValues(forKeys:[.isDirectoryKey])).isDirectory != true {
                throw ReaderError("请选择 wheel 目录。")
            }
            guard version.count == 64, let runtime = Bundle.main.url(forResource:"Runtime",withExtension:"tgz") else {
                throw ReaderError("安装清单或私有运行时缺失。")
            }
            let stage = home.appendingPathComponent("stage-"+id.uuidString)
            try fm.createDirectory(at:stage,withIntermediateDirectories:false)
            defer { try? fm.removeItem(at:stage) }
            report("准备私有运行环境")
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath:"/usr/bin/tar")
            tar.arguments = ["-xzf",runtime.path,"-C",stage.path]
            try tar.run()
            tar.waitUntilExit()
            let folder = stage.appendingPathComponent("python")
            let python = folder.appendingPathComponent("bin/python3.12")
            guard tar.terminationStatus == 0, fm.isExecutableFile(atPath:python.path) else { throw ReaderError("运行时解压失败。") }
            try Task.checkCancellation()
            report(offline == nil ? "开始下载依赖" : "导入离线依赖")
            try LocalEngine.execute(self,executable:python,id:id,work:stage,
                arguments:[manifest.path,Self.source,offline?.path ?? ""],installer:true,report:report)
            report("检查组件")
            try LocalEngine.execute(self,executable:python,id:id,work:stage,arguments:["check"],report:report)
            try Task.checkCancellation()
            let destination=home.appendingPathComponent(version)
            if fm.fileExists(atPath:destination.path) {
                // A damaged installation must not block a successful repair.
                guard executable == nil else { throw ReaderError("组件已由其他进程安装。") }
                try fm.moveItem(at:destination,to:stage.appendingPathComponent("incomplete"))
            }
            try fm.moveItem(at:folder,to:destination)
        }
        if models, let python = executable {
            if fm.fileExists(atPath:modelMarker.path) { try fm.removeItem(at:modelMarker) }
            try LocalEngine.execute(self,executable:python,id:id,work:home,arguments:["models"],report:report)
            try Task.checkCancellation()
            try Data().write(to:modelMarker,options:.atomic)
        }
    }
}

@MainActor final class Components:ObservableObject {
    static let shared = Components()
    @Published var status = [EngineKind:String]()
    @Published var running = [EngineKind:Task<Void,Error>]()
    @Published var usage = [EngineKind:String]()
    @Published var downloadSize = [EngineKind:String]()
    private(set) var started = [EngineKind:Date]()
    private var ids = [EngineKind:UUID]()
    private var measurements = [EngineKind:UUID]()
    func measure(_ kind:EngineKind) {
        let ticket = UUID()
        measurements[kind] = ticket
        Task {
            let bytes = await Task.detached(priority:.utility) {
                Library.diskSize(kind.home) + Library.diskSize(kind.wheels)
            }.value
            guard measurements[kind] == ticket else {return}
            usage[kind] = bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)
        }
    }

    // The installer owns cleanup. Each caller can leave independently.
    private var preparingModels = Set<EngineKind>()
    private var waiters = [EngineKind:[UUID:CheckedContinuation<Void,Error>]]()

    func install(_ kind:EngineKind,offline:URL? = nil,models:Bool = false) async throws {
        try Task.checkCancellation()
        while let previous = running[kind], previous.isCancelled || (models && !preparingModels.contains(kind)) {
            _ = await previous.result
            try Task.checkCancellation()
        }
        let token = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters[kind,default:[:]][token] = continuation
                if running[kind] == nil { start(kind,offline:offline,models:models) }
            }
        } onCancel: {
            Task { @MainActor in
                guard let caller = self.waiters[kind]?.removeValue(forKey:token) else { return }
                if self.waiters[kind]?.isEmpty == true { self.stop(kind) }
                caller.resume(throwing:CancellationError())
            }
        }
        try Task.checkCancellation()
    }

    private func start(_ kind:EngineKind,offline:URL?,models:Bool) {
        let id = UUID()
        ids[kind] = id
        if models { preparingModels.insert(kind) }
        started[kind] = Date()
        status[kind] = "正在准备"
        running[kind] = Task {
            let worker = Task.detached {
                try kind.prepare(id:id,offline:offline,models:models) { text in
                    Task { @MainActor in
                        if self.ids[kind] == id && self.running[kind]?.isCancelled == false {
                            self.status[kind] = text
                        }
                    }
                }
            }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            if Task.isCancelled {
                status[kind] = "已停止，可继续下载"
            } else {
                switch result {
                case .success: status[kind] = models ? "模型准备完成" : "安装完成"
                case .failure(let error): status[kind] = error.localizedDescription
                }
            }
            preparingModels.remove(kind)
            started[kind] = nil
            ids[kind] = nil
            running[kind] = nil
            downloadSize[kind] = nil
            measure(kind)
            finishWaiting(kind,result:result)
        }
    }

    private func finishWaiting(_ kind:EngineKind,result:Result<Void,Error>) {
        guard let callers = waiters.removeValue(forKey:kind) else { return }
        for caller in callers.values { caller.resume(with:result) }
    }
    func stopAll() {
        for kind in EngineKind.allCases where running[kind] != nil { stop(kind) }
    }
    func stop(_ kind:EngineKind) {
        guard let job = running[kind], !job.isCancelled else { return }
        job.cancel()
        status[kind] = "正在停止"
        finishWaiting(kind,result:.failure(ReaderError("组件下载已停止，可重新下载。")))
        if let id = ids[kind] { LocalEngine.stop(id) }
    }
    func require(_ kind:EngineKind,paper:Paper,reason:String) async throws -> Bool {
        if running[kind] == nil && kind.executable == nil {
            let alert = NSAlert()
            alert.messageText = "为《\(paper.title)》安装 \(kind.title)？"
            alert.informativeText = "\(reason)\n依赖约 \(kind.size)，首次使用还需下载模型资源。可在设置中查看进度、暂停或离线导入。"
            alert.addButton(withTitle:"安装并继续")
            if kind == .miner { alert.addButton(withTitle:"本次用基础解析") }
            alert.addButton(withTitle:"取消任务")
            let result = alert.runModal()
            if result == .alertSecondButtonReturn && kind == .miner { return false }
            guard result == .alertFirstButtonReturn else { throw ReaderError("未安装 \(kind.title)，可在队列重试。") }
        }
        if running[kind] != nil || kind.executable == nil { try await install(kind) }
        try Task.checkCancellation()
        guard kind.executable != nil else {throw ReaderError("组件安装未完成，请在组件管理中重试。")}
        return true
    }
    func remove(_ kind:EngineKind,cache:Bool) {
        guard running[kind] == nil else { return }
        let panel = NSAlert()
        panel.messageText = cache ? "清除 \(kind.title) 安装缓存？" : "卸载 \(kind.title) 和本地模型？"
        panel.informativeText = cache ? "未完成的下载也会移到废纸篓。已安装的组件和模型会保留。" : "运行环境、下载缓存与模型会移到废纸篓。不会删除论文、译文或解读。"
        panel.addButton(withTitle:"取消")
        panel.addButton(withTitle:cache ? "清除" : "卸载")
        guard panel.runModal() == .alertSecondButtonReturn else { return }
        do { try uninstall(kind,cache:cache) }
        catch { status[kind] = error.localizedDescription }
    }

    func uninstall(_ kind:EngineKind,cache:Bool) throws {
        guard running[kind] == nil else { throw ReaderError("请先停止组件下载。") }
        let lock = FileManager.default.fileExists(atPath:kind.home.path) ? try kind.acquireLock() : nil
        defer {
            if let lock { close(lock) }
            measure(kind)
        }
        for url in cache ? [kind.wheels] : [kind.home,kind.wheels] where FileManager.default.fileExists(atPath:url.path) {
            try FileManager.default.trashItem(at:url,resultingItemURL:nil)
        }
        status[kind] = nil
    }
}
