import Foundation

/// Opt-in diagnostics contain paper excerpts and model output. Never include request headers.
enum ChatTrace {
    @TaskLocal static var turn=""
    @TaskLocal static var paper=""
    static let destination:URL? = {
        guard let path=ProcessInfo.processInfo.environment["YUREADER_CHAT_TRACE"],path.hasPrefix("/") else {return nil}
        return URL(fileURLWithPath:path,isDirectory:true)
    }()

    static func record(_ event:String,_ value:@autoclosure ()->String) {
        guard let destination,!turn.isEmpty else {return}
        let data=["turn":turn,"paper":paper,"event":event,"value":value(),
                  "time":String(Date().timeIntervalSince1970)]
        do {
            try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let url=destination.appendingPathComponent(UUID().uuidString+".json")
            try JSONEncoder().encode(data).write(to:url,options:.atomic)
        } catch {NSLog("YuReader 问答诊断记录写入失败")}
    }
}

struct ReviewTimedOut:Error {}

extension ChatEngine {
    static func boundedReview(seconds:Double=15,work:@escaping @Sendable () async throws -> String) async throws -> String {
        try await withThrowingTaskGroup(of:String.self) { group in
            group.addTask {try await work()}
            group.addTask {
                try await Task.sleep(nanoseconds:UInt64(seconds*1_000_000_000))
                throw ReviewTimedOut()
            }
            defer {group.cancelAll()}
            guard let first=try await group.next() else {throw CancellationError()}
            return first
        }
    }
}
