import Foundation
import CryptoKit

@main struct UpdateDownload {
    static func main() async throws {
        setbuf(stdout,nil)
        let release=try await AppRelease.latest()
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        guard let pkg=UpdatePackage(release,directory:dir) else {fatalError("missing package")}
        do {
            try pkg.checkSpace(savedBytes:0,available:Int64(pkg.size-1))
            fatalError("short disk accepted")
        } catch UpdatePackage.Failure.space {}
        try pkg.checkSpace(savedBytes:128,available:Int64(pkg.size-128))
        try pkg.checkSpace(savedBytes:0,available:nil)
        for address in ["http://github.com/", "https://github.com.invalid/", "https://name@github.com/", "https://github.com:8080/"] {
            precondition(!UpdatePackage.allowed(URL(string:address)!))
        }
        print("PASS disk shortage, partial capacity, unknown capacity and redirect restrictions")
        print("Release",release.tag_name,pkg.sha,pkg.size)
        func response(_ status:Int,_ range:String)->HTTPURLResponse {
            HTTPURLResponse(url:pkg.url,statusCode:status,httpVersion:nil,headerFields:["Content-Range":range])!
        }
        precondition((try? pkg.startOffset(response(200,""),requested:128))==0)
        precondition((try? pkg.startOffset(response(206,"bytes 0-100/500"),requested:128))==nil)
        precondition((try? pkg.startOffset(response(416,""),requested:128))==nil)
        print("PASS ignored Range resets offset, wrong range and 416 rejected")
        do {
            try await Task { try await pkg.fetch { bytes in
                if bytes>=1048576 {withUnsafeCurrentTask { $0?.cancel() }}
            }
            }.value
        } catch { print("stopped",error.localizedDescription) }
        let resumed=UpdatePackage(release,directory:dir)!
        let offset=resumed.saved
        precondition(offset>0 && offset<pkg.size)
        print("PASS stopped and restored",offset)
        try await resumed.fetch { bytes in
            precondition(bytes>=offset)
            if bytes==offset || bytes==pkg.size {print("received",bytes)}
        }
        let file=try await resumed.verify()
        print("PASS resumed real Release, SHA-256, Developer ID and Gatekeeper",resumed.saved)
        let f=try FileHandle(forWritingTo:file)
        try f.write(contentsOf:Data("corrupt".utf8));try f.close()
        do {_ = try await resumed.verify();fatalError("accepted changed image")} catch UpdatePackage.Failure.checksum {}
        precondition(resumed.saved==0)
        print("PASS modified image blocked and discarded")
    }
}
