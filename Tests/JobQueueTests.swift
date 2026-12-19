import Foundation

@main struct QueueTests {
    enum Failure: Error { case expected }
    @MainActor static func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<2000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds:1_000_000)
        }
        fatalError("queue timed out")
    }

    @MainActor static func main() async {
        var sample=Job(paperID:"test",kind:.translation)
        precondition(sample.compactStatus=="等待翻译")
        sample.status="建立双语排版 · 100% · 第 101–110 页"
        precondition(sample.compactStatus=="翻译 100%")
        for phase in ["排队中","准备翻译组件","正在排版","校验译文","翻译 100%","停止中"] {
            let active = Job(paperID:"A",kind:.translation,status:phase)
            precondition(active.translationTitle.contains("翻译"))
        }
        precondition(sample.translationTitle == "翻译 100%")
        for percent in 0...100 {
            for stage in ["提取术语","模型翻译","中文排版","处理 PDF","已恢复"] {
                let status = "\(stage) · \(percent)% · 第 101–104 页"
                let progress = Job(paperID:"A",kind:.translation,status:status)
                precondition(progress.translationTitle == "翻译 \(percent)%")
            }
        }
        print("PASS 0...100 percent translation labels across stages")
        sample.started=Date(timeIntervalSince1970:0)
        precondition(sample.detail(at:Date(timeIntervalSince1970:92)).contains("1:32"))
        let job=Job(paperID:"test",kind:.deep,status:"精读 4/7")
        precondition(job.compactStatus=="精读 4/7")
        precondition(Job(paperID:"test",kind:.deep,status:"核对公式、训练数据与实验条件").compactStatus=="正在复核")
        print("PASS compact progress and elapsed time")
        let queue = JobQueue()
        var order = [String]()
        var output = [String:String]()
        var failures = [String]()
        var selected = "A"
        var released = Set<String>()
        queue.onFailure = { failures.append($0.paperID) }
        func submit(_ paper:String,_ kind:JobKind) -> UUID? {
            queue.enqueue(paper,kind:kind) { id in
                order.append(paper)
                queue.report(id,"1/3")
                while !released.contains(paper) {
                    try await Task.sleep(nanoseconds:1_000_000)
                }
                if paper == "D" { throw Failure.expected }
                output[paper] = selected
            }
        }
        let a = submit("A",.quick)!
        let b = submit("B",.translation)!
        let c = submit("C",.quick)!
        let skip = submit("skip",.quick)!
        _ = submit("D",.translation)!
        precondition(submit("A",.quick) == nil)
        precondition(queue.count == 5 && queue.isWaiting(c))
        await waitUntil { order.count == 2 }
        precondition(Set(order) == ["A","B"])
        precondition(queue.current("A",.quick)?.status == "1/3")
        queue.cancel(skip)
        selected = "B"
        released.insert("A")
        await waitUntil { order.contains("C") }
        precondition(output["A"] == "B" && output["B"] == nil && !queue.hasWork("A"))
        queue.report(a,"late")
        queue.cancel(b)
        await waitUntil { order.contains("D") }
        released.formUnion(["C","D"])
        await waitUntil { queue.count == 0 }
        precondition(order.suffix(2) == ["C","D"])
        precondition(output["B"] == nil && failures == ["D"] && !queue.hasWork("D"))
        precondition(queue.jobs.count == 1)
        queue.cancel(queue.jobs[0].id)
        precondition(queue.jobs.isEmpty)
        _ = submit("A",.quick)
        _ = submit("A",.translation)
        precondition(queue.count == 2)
        await waitUntil { queue.count == 0 }
        let disk = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:disk) }
        let damaged = Data("[".utf8)
        try! damaged.write(to:disk)
        let invalid = JobQueue(file:disk)
        do { try invalid.restore { _ in nil }; fatalError("expected unreadable queue") } catch {}
        precondition(invalid.enqueue("new",kind:.deep) { _ in } == nil)
        invalid.suspend()
        precondition((try? Data(contentsOf:disk)) == damaged)
        try! FileManager.default.removeItem(at:disk)
        print("PASS unreadable queue preserved on enqueue and suspend")
        let duplicate = Job(paperID:"duplicate",kind:.translation)
        for other in [duplicate,Job(paperID:"duplicate",kind:.translation)] {
            let bytes = try! JSONEncoder().encode([duplicate,other])
            try! bytes.write(to:disk)
            let blocked = JobQueue(file:disk)
            do {try blocked.restore { _ in fatalError() };fatalError("duplicate accepted")} catch {}
            blocked.suspend()
            precondition(blocked.jobs.isEmpty && (try? Data(contentsOf:disk)) == bytes)
        }
        try! FileManager.default.removeItem(at:disk)
        print("PASS duplicate identities and paper tasks fail closed")
        let first = JobQueue(file:disk)
        first.setLimit(1)
        let work: JobQueue.Work = { _ in try await Task.sleep(nanoseconds:60_000_000_000) }
        let firstID = first.enqueue("original",kind:.quick,restart:true,signature:"model",work:work)!
        _ = first.enqueue("pending",kind:.translation,work:work)
        let cancelled = first.enqueue("cancelled",kind:.translation,work:work)!
        first.cancel(cancelled)
        precondition(first.runningCount == 1 && first.count == 2)
        var quiet=Job(paperID:"quiet",kind:.translation,status:"翻译 40%")
        quiet.lastProgress=Date(timeIntervalSince1970:1)
        precondition(quiet.quietTime(at:Date(timeIntervalSince1970:120)).isEmpty)
        precondition(quiet.quietTime(at:Date(timeIntervalSince1970:121)).contains("2 分钟"))
        let progressQueue = JobQueue()
        let id=progressQueue.enqueue("live",kind:.translation,work:work)!
        progressQueue.report(id,"翻译 42%")
        progressQueue.report(id,"翻译 37%")
        precondition(progressQueue.current("live",.translation)?.translationPercent==42)
        progressQueue.cancel(id)
        progressQueue.report(id,"翻译 90%")
        precondition(progressQueue.current("live",.translation)?.status=="停止中")
        print("PASS late progress, idle interval and stop state")
        first.report(firstID,"sensitive progress detail")
        first.suspend()
        precondition(!(try! String(contentsOf:disk,encoding:.utf8)).contains("sensitive progress"))
        await waitUntil { first.runningCount == 0 }

        let reopened = JobQueue(file:disk)
        reopened.setLimit(1)
        var restored = [String]()
        try! reopened.restore { job in
            if job.id == firstID { precondition(job.restart && job.signature == "model") }
            return { _ in
                restored.append(job.paperID)
                if job.paperID == "pending" { throw Failure.expected }
                try await Task.sleep(nanoseconds:100_000_000)
            }
        }
        await waitUntil { restored == ["original"] }
        reopened.setLimit(3)
        precondition(reopened.runningCount == 2)
        reopened.setLimit(0)
        precondition(reopened.limit == 1 && reopened.runningCount == 2)
        await waitUntil { reopened.count == 0 }
        precondition(restored == ["original","pending"] && reopened.failedCount == 1)
        let again = JobQueue(file:disk)
        try! again.restore { _ in work }
        precondition(again.count == 0 && again.failedCount == 1)
        let failedID = again.jobs[0].id
        again.retry(failedID) { id in precondition(id == failedID) }
        await waitUntil { again.count == 0 }
        let finalQueue = JobQueue(file:disk)
        try! finalQueue.restore { _ in work }
        precondition(finalQueue.jobs.isEmpty)
        print("PASS restart persistence, cancelled task exclusion, limit changes, failed retry identity, completion cleanup")
        print("PASS parallel limit, FIFO, deduplication, per-paper status, selection changes, cancellation, failures, same-paper tasks")
    }
}
