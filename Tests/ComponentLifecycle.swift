import Foundation

@main struct ComponentLifecycle {
    @MainActor static func main() async throws {
        let fm=FileManager.default
        let args=CommandLine.arguments
        let home=URL(fileURLWithPath:args[1]).resolvingSymlinksInPath()
        for url in [Library.root,Library.cache] {
            precondition(url.resolvingSymlinksInPath().path.hasPrefix(home.path+"/"))
        }
        let manager=Components.shared
        precondition(!fm.fileExists(atPath:Library.engines.path))
        let empty=home.appendingPathComponent("Empty")
        try fm.createDirectory(at:empty,withIntermediateDirectories:true)
        if args.last == "--cancel" {
            let queue = JobQueue()
            let kind = EngineKind.translate
            var entered = 0
            @MainActor func enqueue(_ paper:String) -> UUID {
                queue.enqueue(paper,kind:.translation) { _ in
                    entered += 1
                    try await manager.install(kind,offline:empty)
                }!
            }
            @MainActor func wait(_ predicate:()->Bool) async throws {
                for _ in 0..<500 {
                    if predicate() {return}
                    try await Task.sleep(nanoseconds:5_000_000)
                }
                preconditionFailure("component cancellation timed out")
            }
            let first=enqueue("A")
            _ = enqueue("B")
            try await wait {entered==2 && manager.running[kind] != nil}
            queue.cancel(first)
            precondition(queue.current("A",.translation)?.status == "停止中")
            try await wait {queue.current("A",.translation)==nil}
            precondition(manager.running[kind]?.isCancelled == false && queue.current("B",.translation) != nil)
            manager.stop(kind)
            try await wait {queue.current("B",.translation)==nil}
            precondition(queue.jobs.count==1 && queue.failedCount==1)
            print("PASS queue stop preserves shared install, settings stop releases remaining translation")
            let again=enqueue("A")
            try await wait {entered==3 && manager.running[kind]?.isCancelled == false}
            queue.cancel(again)
            try await wait {queue.current("A",.translation)==nil && manager.running.isEmpty}
            precondition(manager.status[kind]=="已停止，可继续下载")
            print("PASS retry after stop and last waiter cancellation")
            return
        }
        for kind in EngineKind.allCases {
            let stale=kind.home.appendingPathComponent("stage-"+UUID().uuidString)
            try fm.createDirectory(at:stale,withIntermediateDirectories:true)
            let unrelated=kind.home.appendingPathComponent("stage-not-a-job")
            try Data([1]).write(to:unrelated)
            let lock=try kind.acquireLock()
            do {
                try manager.uninstall(kind,cache:true)
                preconditionFailure("uninstall should respect another installer's lock")
            } catch {}
            close(lock)
            do {
                try await manager.install(kind,offline:empty)
                preconditionFailure("an empty offline directory must fail")
            } catch {
                precondition(error.localizedDescription.contains("离线目录缺少有效文件"),error.localizedDescription)
            }
            precondition(kind.executable == nil && manager.running.isEmpty)
            precondition(!fm.fileExists(atPath:stale.path) && fm.fileExists(atPath:unrelated.path))
            print("PASS",kind.rawValue,"isolated runtime, exclusive lock, interrupted staging, invalid offline directory")
            guard args.count==3 else {continue}
            let source=URL(fileURLWithPath:args[2]).appendingPathComponent(kind.rawValue)
            try fm.createDirectory(at:kind.home.appendingPathComponent(kind.version),withIntermediateDirectories:true)
            try await manager.install(kind,offline:source)
            guard let python=kind.executable else {preconditionFailure("runtime missing")}
            try LocalEngine.execute(kind,executable:python,id:UUID(),work:kind.home,arguments:["check"]) { print($0) }
            print("PASS",kind.rawValue,"offline repair and published runtime")
        }
    }
}
