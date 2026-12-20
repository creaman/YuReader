import Foundation
import os

enum LocalEngine {
    private static let lock = NSLock()
    private static var tasks = [UUID:Process]()

    static func stop(_ id:UUID) {
        lock.lock()
        defer { lock.unlock() }
        if let task = tasks[id], task.isRunning { task.terminate() }
    }
    static func run(_ name:String, script:String, id:UUID, work:URL, arguments:[String], key:String = "", provider:ModelProvider = .custom, report:(String)->Void) throws {
        guard let kind = EngineKind(rawValue:name), let executable = kind.executable,
              let file = Bundle.main.url(forResource:script,withExtension:"py") else {
            throw ReaderError("请在组件管理中安装相应组件。")
        }
        try execute(kind,executable:executable,id:id,work:work,arguments:[file.path]+arguments,key:key,provider:provider,report:report)
    }

    private static func forward(_ payload:String,base:URL,key:String,provider:ModelProvider,to pipe:FileHandle,failure:OSAllocatedUnfairLock<ModelHTTPError?>) async {
        var status=502, data=Data()
        if let body=Data(base64Encoded:payload),
           let object=try? JSONSerialization.jsonObject(with:body) as? [String:Any],
           object["messages"] is [Any], object["stream"] as? Bool != true {
            let session=ModelTransport.session()
            defer {session.invalidateAndCancel()}
            let policy = ModelPolicy(provider:provider,model:object["model"] as? String ?? "")
            var request=URLRequest(url:base.appendingPathComponent("chat/completions"),timeoutInterval:policy.timeout)
            request.httpMethod="POST"
            request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject:policy.body(object))
            if let (bytes,response)=try? await ModelScheduler.shared.request(base,operation:{
                try await session.data(for:request)
            }),let http=response as? HTTPURLResponse {
                status=http.statusCode
                data=bytes
            }
        }
        guard !Task.isCancelled else {return}
        let object = try? JSONSerialization.jsonObject(with:data) as? [String:Any]
        if status != 200 || object?["error"] != nil {
            let error = ModelHTTPError.response(status,data:data,key:key)
            failure.withLock { $0 = error }
        } else {
            TokenMeter.current?.record(object?["usage"] as? [String:Any])
        }
        try? pipe.write(contentsOf:Data("\(status) \(data.base64EncodedString())\n".utf8))
    }

    static func execute(_ kind:EngineKind,executable:URL,id:UUID,work:URL,arguments:[String],
                        key:String = "",provider:ModelProvider = .custom,installer:Bool = false,report:(String)->Void) throws {
        let name = kind.rawValue
        let home = kind.home
        guard let file = Bundle.main.url(forResource:installer ? "install" : "resources",withExtension:"py") else {
            throw ReaderError("缺少组件脚本。")
        }
        let task = Process(), input = Pipe(), output = Pipe()
        task.executableURL = executable
        task.currentDirectoryURL = work
        task.environment = ["HOME":home.path,"PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8",
                            "TMPDIR":NSTemporaryDirectory(),"TOKENIZERS_PARALLELISM":"false",
                            "YUREADER_WHEELS":kind.wheels.path,"HF_HOME":home.appendingPathComponent("hf").path]
        var endpoint:URL?
        if !installer,name=="Translate",let i=arguments.firstIndex(of:"--openai-base-url"),arguments.indices.contains(i+1),let url=URL(string:arguments[i+1]) {
            endpoint=url
            task.environment?["YU_SCHEDULE"]="1"
        }
        let source = EngineKind.source
        task.arguments = ["-I","-B","-u",file.path] + (installer ? [] : [name,source]) + arguments
        task.standardInput = input
        task.standardOutput = output
        task.standardError = endpoint == nil ? output : FileHandle.nullDevice
        try Task.checkCancellation()
        try task.run()
        lock.lock()
        tasks[id] = task
        lock.unlock()
        defer {
            lock.lock()
            tasks[id] = nil
            lock.unlock()
            if task.isRunning { task.terminate(); task.waitUntilExit() }
        }
        try Task.checkCancellation()
        let remoteFailure = OSAllocatedUnfairLock<ModelHTTPError?>(initialState:nil)
        var pending:Task<Void,Never>?
        defer {pending?.cancel();try? input.fileHandleForWriting.close()}
        if endpoint == nil {
            try input.fileHandleForWriting.write(contentsOf:Data((key+"\n").utf8))
            try input.fileHandleForWriting.close()
        }
        var buffer = Data(), last = "启动引擎", failure: String?
        while true {
            let data = output.fileHandleForReading.availableData
            if data.isEmpty { break }
            buffer.append(data)
            while let end = buffer.firstIndex(of:10) {
                let line = String(decoding:buffer[..<end],as:UTF8.self)
                buffer.removeSubrange(...end)
                if let endpoint,line.hasPrefix("YU_CHAT ") {
                    let payload=String(line.dropFirst(8))
                    pending=Task {
                        await forward(payload,base:endpoint,key:key,provider:provider,to:input.fileHandleForWriting,failure:remoteFailure)
                    }
                } else if name == "Translate", line == "YU_TRANSLATION_ASSETS_READY" {
                    try? Data().write(to:kind.marker(source:source),options:.atomic)
                } else if line.hasPrefix("YU_ERROR ") {
                    if name == "Translate" {try? FileManager.default.removeItem(at:kind.marker(source:source))}
                    failure = String(line.dropFirst(9))
                } else if line.hasPrefix("READER ") {
                    last = String(line.dropFirst(7))
                    report(last)
                }
            }
            if buffer.count > (endpoint == nil ? 65536 : 12*1024*1024) { buffer.removeAll() }
        }
        task.waitUntilExit()
        try Task.checkCancellation()
        guard task.terminationStatus == 0 else {
            if let error = remoteFailure.withLock({ $0 }) {throw error}
            if let failure { throw ReaderError(failure) }
            throw ReaderError("\(kind.title)中断（\(last)），请检查引擎资源、网络和模型配置。")
        }
    }
}
