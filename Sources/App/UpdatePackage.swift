import Foundation
import CryptoKit

struct UpdatePackage: Sendable {
    let url:URL
    let size:Int
    let sha:String
    let directory:URL

    init?(_ release:AppRelease, directory:URL) {
        guard let url=release.download,
              let asset=release.assets.first(where:{$0.browser_download_url==url.absoluteString && $0.name=="YuReader.dmg" && $0.state=="uploaded"}),
              (1...2_000_000_000).contains(asset.size),
              let digest=asset.digest,digest.range(of:"^sha256:[0-9a-f]{64}$",options:.regularExpression) != nil,
              digest.utf8.count==71 else {return nil}
        self.url=url
        self.size=asset.size
        self.sha=String(digest.dropFirst(7))
        self.directory=directory
    }

    var partial:URL {directory.appendingPathComponent(sha+".part")}
    var file:URL {directory.appendingPathComponent(sha+".dmg")}
    var saved:Int {
        for path in [file,partial] {
            if let n=try? path.resourceValues(forKeys:[.fileSizeKey]).fileSize,n<=size {return n}
        }
        return 0
    }

    enum Failure:String,LocalizedError {
        case invalid="服务器返回的下载范围无效，请重试。"
        case space="磁盘空间不足，请释放空间后继续下载。"
        case incomplete="下载中断，已保留进度。"
        case checksum="安装包校验失败，已丢弃损坏文件。"
        case signature="开发者签名验证失败，已阻止打开。"
        case gatekeeper="macOS 未通过安装包安全检查，请稍后重试。"
        var errorDescription:String? {rawValue}
    }

    static func allowed(_ url:URL)->Bool {
        guard url.scheme=="https",let host=url.host,url.user==nil,url.password==nil,url.port==nil || url.port==443 else {return false}
        return ["github.com","release-assets.githubusercontent.com","objects.githubusercontent.com"].contains(host)
    }

    func startOffset(_ response:HTTPURLResponse,requested:Int) throws -> Int {
        guard let u=response.url,Self.allowed(u) else {throw Failure.invalid}
        switch response.statusCode {
        case 200: return 0
        case 206:
            guard response.value(forHTTPHeaderField:"Content-Range")=="bytes \(requested)-\(size-1)/\(size)" else {throw Failure.invalid}
            return requested
        default: throw URLError(.badServerResponse)
        }
    }

    func checkSpace(savedBytes:Int,available:Int64?) throws {
        if let available,available < Int64(size-savedBytes) {throw Failure.space}
    }

    func fetch(report:@escaping @Sendable (Int) async -> Void) async throws {
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        for item in try fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) where
            item.lastPathComponent.range(of:"^[0-9a-f]{64}\\.(part|dmg)$",options:.regularExpression) != nil &&
            !fm.fileExists(atPath:item.appendingPathExtension("json").path) &&
            ![partial.lastPathComponent,file.lastPathComponent].contains(item.lastPathComponent) {try? fm.removeItem(at:item)}
        if fm.fileExists(atPath:file.path) {return}
        let offset=saved
        if offset==size {return}
        let available=try? directory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        try checkSpace(savedBytes:offset,available:available)
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:45)
        request.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        if offset>0 { request.setValue("bytes=\(offset)-",forHTTPHeaderField:"Range") }
        let session=URLSession(configuration:.ephemeral,delegate:ReleaseRedirect(),delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        let (stream,response)=try await session.bytes(for:request)
        guard let http=response as? HTTPURLResponse else {throw Failure.invalid}
        var count=try startOffset(http,requested:offset)
        try Task.checkCancellation()
        if count==0 {try Data().write(to:partial,options:.atomic)}
        let handle=try FileHandle(forWritingTo:partial)
        defer {try? handle.close()}
        guard try handle.seekToEnd()==UInt64(count) else {throw Failure.invalid}
        await report(count)
        var buffer=Data()
        let chunk=128*1024
        buffer.reserveCapacity(chunk)
        for try await byte in stream {
            buffer.append(byte)
            if buffer.count==chunk || count+buffer.count==size {
                try Task.checkCancellation()
                guard count+buffer.count<=size else {throw Failure.invalid}
                try handle.write(contentsOf:buffer)
                count+=buffer.count
                buffer.removeAll(keepingCapacity:true)
                await report(count)
            }
        }
        guard count==size,buffer.isEmpty else {throw Failure.incomplete}
    }

    static func matches(_ path:URL,sha:String,size:Int? = nil) throws -> Bool {
        let input=try FileHandle(forReadingFrom:path)
        defer {try? input.close()}
        var hash=SHA256(), count=0
        while let data=try input.read(upToCount:1<<20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data:data)
            count+=data.count
            if let size, count>size {return false}
        }
        if let size, count != size {return false}
        return hash.finalize().map({String(format:"%02x",$0)}).joined()==sha
    }

    func verify() async throws -> URL {
        let fm=FileManager.default
        let existing=fm.fileExists(atPath:file.path)
        let path=existing ? file:partial
        guard try Self.matches(path,sha:sha,size:size) else {
            try fm.removeItem(at:path)
            throw Failure.checksum
        }
        if !existing {try fm.moveItem(at:partial,to:file)}
        let requirement = #"identifier YuReader and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "83Q6YSVPDL""#
        for (tool,args,error) in [
            ("/usr/bin/codesign",["--verify","--strict","-R="+requirement],Failure.signature),
            ("/usr/sbin/spctl",["--assess","--type","open","--context","context:primary-signature"],Failure.gatekeeper)
        ] {
            try Task.checkCancellation()
            let process=Process()
            process.executableURL=URL(fileURLWithPath:tool)
            process.arguments=args+[file.path]
            process.standardError=FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus==0 else {
                if error == .signature {try? fm.removeItem(at:file)}
                throw error
            }
        }
        return file
    }
}

private final class ReleaseRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        guard let url=request.url,UpdatePackage.allowed(url) else {completionHandler(nil);return}
        var next=request
        next.setValue(task.originalRequest?.value(forHTTPHeaderField:"Range"),forHTTPHeaderField:"Range")
        next.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        completionHandler(next)
    }
}
