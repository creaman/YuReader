import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
import Glibc
#endif

@main @MainActor struct StabilityTests {
    static func drain(_ q:JobQueue) async throws {
        for _ in 0..<1000 where q.count > 0 { try await Task.sleep(nanoseconds:5_000_000) }
        precondition(q.count == 0 && q.jobs.isEmpty)
    }
    static func main() async throws {
        let directory=URL(fileURLWithPath:CommandLine.arguments[2])
        let disk=directory.appendingPathComponent("tasks.json")
        let checkpoint=directory.appendingPathComponent("checkpoint")
        let q=JobQueue(file:disk)
        q.setLimit(1)
        switch CommandLine.arguments[1] {
        case "crash":
            q.enqueue("active",kind:.deep) { id in
                try Data(id.uuidString.utf8).write(to:checkpoint,options:.atomic)
                raise(SIGKILL)
            }
            q.enqueue("pending",kind:.quick) { _ in fatalError() }
            q.cancel(q.enqueue("cancelled",kind:.knowledge) { _ in fatalError() }!)
            try await drain(q)
            fatalError()
        case "resume":
            let saved=try String(contentsOf:checkpoint,encoding:.utf8)
            var seen=[String]()
            try q.restore { job in
                { id in
                    if job.paperID=="active" { precondition(id.uuidString==saved) }
                    seen.append(job.paperID)
                }
            }
            try await drain(q)
            precondition(seen==["active","pending"])
            try q.restore { _ in fatalError() }
        default:
            var errors=0
            q.onStorageError={ _ in errors+=1 }
            let a=q.enqueue("a",kind:.deep){ _ in try await Task.sleep(nanoseconds:1_000_000_000) }!
            let b=q.enqueue("b",kind:.quick){ _ in fatalError() }!
            let manager=FileManager.default
            try manager.removeItem(at:disk)
            try manager.createDirectory(at:disk,withIntermediateDirectories:false)
            q.cancel(a);q.cancel(b)
            precondition(errors==2 && q.isWaiting(b) && q.jobs[0].status != "停止中")
            try manager.removeItem(at:disk)
            q.cancel(b);q.cancel(a)
            try await drain(q)
            print("PASS storage rollback on cancel")
            for limit in 1...6 {
                q.setLimit(limit)
                var peak=0,live=0,seen=Set<UUID>()
                for i in 0..<40 {
                    let kind:JobKind=[.quick,.deep,.knowledge,.translation][i%4]
                    let name=String(i/4)
                    let id=q.enqueue(name,kind:kind) { id in
                        precondition(seen.insert(id).inserted)
                        live+=1
                        peak=max(peak,live)
                        defer {live-=1}
                        try await Task.sleep(nanoseconds:5_000_000)
                    }
                    precondition(id != nil && q.enqueue(name,kind:kind){ _ in fatalError() } == nil)
                }
                try await drain(q)
                precondition(seen.count==40 && peak==limit && live==0)
                print("PASS tasks",seen.count,"peak",peak)
            }
            q.enqueue("done",kind:.quick) { _ in q.suspend() }
            try await drain(q)
            try q.restore { _ in fatalError() }
            print("PASS completion during shutdown")
            try await network()
        }
    }
    static func network() async throws {
        let url=URL(string:"http://127.0.0.1:18419/")!
        let scheduler=ModelScheduler()
        let server=Process()
        server.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        server.arguments=["-B","Tests/recovery.py"]
        try server.run()
        defer { if server.isRunning {server.terminate()} }
        var attempts=0
        let start=Date()
        let (data,_)=try await scheduler.request(url) {
            attempts+=1
            return try await URLSession.shared.data(from:url)
        }
        precondition(attempts==4 && String(decoding:data,as:UTF8.self)=="ok" && Date().timeIntervalSince(start)>=4)
        print("PASS refused → 503 → 429 → 200",attempts,Date().timeIntervalSince(start))
        for code in [401,403,429,502] {
            attempts=0
            _=try await scheduler.request(url) {
                attempts+=1
                return (0,HTTPURLResponse(url:url,statusCode:code,httpVersion:nil,headerFields:["Retry-After":"1"])!)
            }
            precondition(attempts==(code>=429 ? 4 : 1))
            print("PASS status",code,"attempts",attempts)
        }
        for code in [URLError.timedOut,.networkConnectionLost,.notConnectedToInternet] {
            attempts=0
            do {
                _=try await scheduler.request(url) { () async throws -> (Int,URLResponse) in
                    attempts+=1
                    throw URLError(code)
                }
                fatalError()
            } catch let error as URLError {
                precondition(error.code==code && attempts==(code == .notConnectedToInternet ? 4 : 1))
                print("PASS transport",code.rawValue,"attempts",attempts)
            }
        }
        let task=Task {
            try await scheduler.request(url) { () async throws -> (Int,URLResponse) in
                throw URLError(.cannotConnectToHost)
            }
        }
        try await Task.sleep(nanoseconds:200_000_000)
        task.cancel()
        do { _=try await task.value; fatalError() } catch is CancellationError {}
        print("PASS retry cancellation")
    }
}
