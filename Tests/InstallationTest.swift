import Foundation
import CryptoKit

@main struct InstallationTest {
    static func main() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        let source = URL(fileURLWithPath:CommandLine.arguments[1])
        let version = CommandLine.arguments[2], build = Int(CommandLine.arguments[3])!
        let bytes = try Data(contentsOf:source)
        let digest = SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
        let data = """
        {"tag_name":"v\(version)","draft":false,"prerelease":false,"assets":[
        {"name":"YuReader.dmg","size":\(bytes.count),"digest":"sha256:\(digest)","state":"uploaded",
        "browser_download_url":"https://github.com/creaman/YuReader/releases/download/v\(version)/YuReader.dmg"}]}
        """
        let release = try JSONDecoder().decode(AppRelease.self,from:Data(data.utf8))
        let package = UpdatePackage(release,directory:dir)!
        try bytes.write(to:package.file)
        let other = dir.appendingPathComponent("user.dmg")
        try Data().write(to:other)
        let volume = try await UpdateInstallation.prepare(package,release:release)
        let receipt = package.file.appendingPathExtension("json")
        let app = URL(fileURLWithPath:"/Applications/YuReader.app")
        func exists(_ url:URL) -> Bool { fm.fileExists(atPath:url.path) }
        precondition(exists(receipt) && exists(volume))
        print("PASS verified and mounted", volume.path)
        await UpdateInstallation.cleanup(in:dir,application:app,version:version,build:build-1)
        await UpdateInstallation.cleanup(in:dir,application:app,version:"0.9.0",build:build)
        await UpdateInstallation.cleanup(in:dir,application:volume.appendingPathComponent("YuReader.app"),version:version,build:build)
        precondition(exists(package.file) && exists(volume) && exists(receipt))
        let second = try await UpdateInstallation.prepare(package,release:release)
        precondition(second == volume)
        print("PASS old build, old version, launch from DMG and reuse")
        let held = try FileHandle(forReadingFrom:volume.appendingPathComponent("YuReader.app/Contents/Info.plist"))
        await UpdateInstallation.cleanup(in:dir,application:app,version:version,build:build)
        try held.close()
        precondition(exists(package.file) && exists(receipt) && exists(volume))
        print("PASS busy disk retained")
        await UpdateInstallation.cleanup(in:dir,application:app,version:version,build:build)
        precondition(!exists(package.file) && !exists(volume) && !exists(receipt) && exists(other))
        print("PASS matching upgrade unmounted and removed only the verified cache")
        try fm.removeItem(at:dir)
    }
}
