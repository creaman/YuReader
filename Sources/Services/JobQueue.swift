import Foundation

enum JobKind: String, Codable {
    case translation = "翻译"
    case quick = "速读", deep = "精读", knowledge = "知识库"
}

struct Job: Identifiable, Codable {
    var id = UUID()
    let paperID: String
    let kind: JobKind
    var restart = false
    var signature = ""
    var status = "排队中"
    var started: Date?
    var lastProgress: Date?
    var translationPercent: Int? { kind == .translation ? Self.percent(status) : nil }
    static func percent(_ status:String) -> Int? {
        guard let match = status.range(of:#"(?<![0-9.])(?:100|[0-9]{1,2})(?=%)"#,options:.regularExpression) else { return nil }
        return Int(status[match])
    }
    var failure: String?

    var translationTitle: String {
        switch status {
        case "排队中": return "等待翻译"
        case "停止中": return "停止翻译中"
        default:
            let label = compactStatus
            if label.hasPrefix("翻译 ") { return label }
            if label == "正在排版" { return "翻译排版" }
            if label == "核验译文" { return "翻译校验" }
            return "准备翻译"
        }
    }

    var compactStatus:String {
        let name=kind.rawValue
        if failure != nil {return name+"失败"}
        if status=="排队中" {return "等待"+name}
        if status=="停止中" {return "停止中"}
        if kind == .translation {
            if let percent=translationPercent {return "翻译 " + String(percent) + "%"}
            if status.contains("排版") {return "正在排版"}
            if status.contains("校验") {return "核验译文"}
            return "准备翻译"
        }
        if status.contains("精读") || status.contains("图表"),
           let part=status.range(of:#"(?<![0-9])[0-9]{1,3}/[0-9]{1,3}(?![0-9])"#,options:.regularExpression) {
            return (status.contains("图表") ? "图表 ":"精读 ")+String(status[part])
        }
        if status.contains("核") {return "正在复核"}
        if status.contains("保存") {return "正在保存"}
        if status.contains("图表") {return "提取图表"}
        if status.contains("全文") || status.contains("事实") || status.contains("案例") {return "理解全文"}
        if status.contains("解析") || status.contains("文字") {return "正在解析"}
        if kind == .knowledge || status.contains("索引") {return "建立索引"}
        return "生成"+name
    }

    func detail(at time:Date)->String {
        let label=kind.rawValue+" · "+(failure ?? status)
        guard active,let started,status != "排队中" else {return label}
        let seconds=max(0,Int(time.timeIntervalSince(started)))
        let elapsed = String(format:"%d:%02d",seconds/60,seconds%60)
        return label+"\n已用时 "+elapsed+quietTime(at:time)
    }
    func quietTime(at time:Date) -> String {
        guard active,status != "停止中",let lastProgress else {return ""}
        let minutes = Int(time.timeIntervalSince(lastProgress)/60)
        return minutes >= 2 ? " · 距上次进度更新 " + String(minutes) + " 分钟" : ""
    }
    var active: Bool { failure == nil }
}

@MainActor final class JobQueue {
    typealias Work = @MainActor (UUID) async throws -> Void
    private(set) var jobs: [Job] = []
    private var waiting: [UUID:Work] = [:]
    private var running: [UUID:Task<Void,Never>] = [:]
    private var stopping = Set<UUID>()
    private var suspended = false
    private var unreadable = false
    private let file: URL?
    private(set) var limit = 2
    var changed: () -> Void = {}
    var onFailure: (Job) -> Void = { _ in }
    var onStorageError: (Error) -> Void = { _ in }
    var onDiscard: (Job) -> Void = { _ in }
    var count: Int { running.count + waiting.count }
    var runningCount: Int { running.count }
    var failedCount: Int { jobs.filter { !$0.active }.count }

    init(file:URL? = nil) { self.file = file }

    func setLimit(_ n:Int) {
        limit = min(6,max(1,n))
        advance()
    }
    func current(_ paperID:String?, _ kind:JobKind) -> Job? {
        jobs.first { $0.paperID == paperID && $0.kind == kind && $0.active }
    }
    func hasWork(_ paperID:String) -> Bool {
        jobs.contains { $0.paperID == paperID && $0.active }
    }
    func isWaiting(_ id:UUID) -> Bool { waiting[id] != nil }

    // Save only task metadata. Credentials and model responses never enter the queue.
    @discardableResult private func persist() -> Bool {
        guard !unreadable else { return false }
        guard let file else { return true }
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            let records = jobs.filter { !stopping.contains($0.id) }.map { job in
                var copy = job
                // Live status may contain service diagnostics. Restore only scheduling state.
                copy.status = job.active ? "排队中" : "失败"
                copy.started = nil
                copy.lastProgress = nil
                if !job.active { copy.failure = "上次执行失败，可重试或查看诊断日志。" }
                return copy
            }
            try JSONEncoder().encode(records).write(to:file,options:.atomic)
            return true
        } catch { onStorageError(error); return false }
    }

    func restore(_ factory:(Job)->Work?) throws {
        guard jobs.isEmpty, let file, FileManager.default.fileExists(atPath:file.path) else { return }
        let records:[Job]
        do {
            records = try JSONDecoder().decode([Job].self,from:Data(contentsOf:file))
            var ids = Set<UUID>()
            var kinds = [String:Set<JobKind>]()
            for job in records {
                guard ids.insert(job.id).inserted,
                      kinds[job.paperID, default: []].insert(job.kind).inserted else {
                    throw NSError(domain:"YuReader",code:2,userInfo:[NSLocalizedDescriptionKey:"任务记录重复，已保留原文件并暂停队列。"])
                }
            }
            unreadable = false
        } catch {
            unreadable = true
            throw error
        }
        for var job in records {
            guard let work = factory(job) else { continue }
            if job.active {
                job.started = nil
                job.lastProgress = nil
                job.status = "排队中"
                waiting[job.id] = work
            }
            jobs.append(job)
        }
        // Do not rewrite the only on-disk copy just because the app was opened.
        advance()
    }

    func suspend() {
        suspended = true
        persist()
        for task in running.values { task.cancel() }
    }

    @discardableResult
    func enqueue(_ paperID:String, kind:JobKind, restart:Bool = false, signature:String = "", work:@escaping Work) -> UUID? {
        if unreadable {
            onStorageError(NSError(domain:"YuReader",code:1,userInfo:[NSLocalizedDescriptionKey:"无法读取原任务队列，已保留原文件。请恢复 tasks.json 后重新启动。"]))
            return nil
        }
        guard !suspended, current(paperID,kind) == nil else { return nil }
        let previous = jobs
        let replaced = jobs.first { $0.paperID == paperID && $0.kind == kind }
        if let replaced { jobs.removeAll { $0.id == replaced.id } }
        let job = Job(paperID:paperID,kind:kind,restart:restart,signature:signature)
        jobs.append(job)
        guard persist() else { jobs = previous; return nil }
        if let replaced { onDiscard(replaced) }
        waiting[job.id] = work
        advance()
        return job.id
    }

    func retry(_ id:UUID, work:@escaping Work) {
        guard !suspended, let index = jobs.firstIndex(where:{ $0.id == id && !$0.active }) else { return }
        let previous = jobs
        var job = jobs.remove(at:index)
        job.failure = nil
        job.lastProgress = nil
        job.started = nil
        job.status = "排队中"
        jobs.append(job)
        guard persist() else { jobs = previous; return }
        waiting[id] = work
        advance()
    }

    func report(_ id:UUID, _ message:String) {
        guard let i = jobs.firstIndex(where:{$0.id == id}), running[id]?.isCancelled == false,
              jobs[i].status != message else { return }
        if let current = jobs[i].translationPercent,
           let value = Job.percent(message), value < current { return }
        jobs[i].status = message
        jobs[i].lastProgress = Date()
        changed()
    }

    func cancel(_ id:UUID) {
        guard let i = jobs.firstIndex(where:{$0.id == id}) else { return }
        if let task = running[id] {
            guard stopping.insert(id).inserted else { return }
            guard persist() else { stopping.remove(id); return }
            jobs[i].status = "停止中"
            task.cancel()
        } else {
            let job = jobs.remove(at:i)
            guard persist() else { jobs.insert(job,at:i); return }
            waiting[id] = nil
            onDiscard(job)
        }
        changed()
    }

    private func advance() {
        guard !suspended else { changed(); return }
        while running.count < limit, let job = jobs.first(where:{ waiting[$0.id] != nil }),
              let work = waiting.removeValue(forKey:job.id) {
            let id = job.id
            running[id] = Task {
                var completed = false
                defer {
                    running[id] = nil
                    if suspended && !completed && !stopping.contains(id) {
                        changed()
                    } else {
                        jobs.removeAll { $0.id == id && $0.active }
                        stopping.remove(id)
                        if persist() && !jobs.contains(where:{ $0.id == id }) { onDiscard(job) }
                        advance()
                    }
                }
                do {
                    try Task.checkCancellation()
                    try await work(id)
                    completed = true
                } catch {
                    guard !Task.isCancelled, let i = jobs.firstIndex(where:{$0.id == id}) else { return }
                    jobs[i].failure = error.localizedDescription
                    onFailure(jobs[i])
                }
            }
            if let i=jobs.firstIndex(where:{$0.id==id}) {jobs[i].started=Date()}
            report(id,"准备中")
        }
        changed()
    }
}
