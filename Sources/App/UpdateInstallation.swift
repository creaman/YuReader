import Foundation

// Persist only the verified cache identity and the target version. Never read
// a file path or a device name from the receipt.
struct UpdateInstallation: Codable, Sendable {
    let version: String
    let build: Int
    let sha: String

    private static func imageTool(_ arguments: [String]) throws -> Data {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.mount }
        return data
    }

    enum Failure: String, LocalizedError {
        case mount = "无法打开安装磁盘，请在访达中查看安装包。"
        case version = "安装包与发布版本不符，请检查发行页。"
        var errorDescription: String? { rawValue }
    }

    static func volumes(for file: URL) throws -> [URL] {
        let data = try imageTool(["info","-plist"])
        guard let plist = try PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
              let images = plist["images"] as? [[String:Any]] else { throw Failure.mount }
        var result = [URL]()
        for image in images {
            guard let path = image["image-path"] as? String,
                  URL(fileURLWithPath:path).resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path else { continue }
            guard let entities = image["system-entities"] as? [[String:Any]] else { throw Failure.mount }
            let mounts = entities.compactMap { $0["mount-point"] as? String }
            guard mounts.count == 1, let path = mounts.first, path.hasPrefix("/Volumes/") else { throw Failure.mount }
            result.append(URL(fileURLWithPath:path,isDirectory:true))
        }
        return result
    }

    static func prepare(_ package: UpdatePackage, release: AppRelease) async throws -> URL {
        let file = try await package.verify()
        let existing = try volumes(for:file)
        if existing.isEmpty {
            _ = try imageTool(["attach","-readonly","-nobrowse","-noautoopen","-plist",file.path])
        }
        guard let volume = try volumes(for:file).first else { throw Failure.mount }
        do {
            let data = try Data(contentsOf:volume.appendingPathComponent("YuReader.app/Contents/Info.plist"))
            guard let info = try PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
                  info["CFBundleIdentifier"] as? String == "com.xueqiusoft.yureader",
                  let version = info["CFBundleShortVersionString"] as? String,
                  let number = info["CFBundleVersion"] as? String, let build = Int(number), build > 0,
                  try release.compare(to:version,build:build) == .orderedSame else { throw Failure.version }
            let receipt = Self(version:version,build:build,sha:package.sha)
            try JSONEncoder().encode(receipt).write(to:file.appendingPathExtension("json"),options:.atomic)
            return volume
        } catch {
            if existing.isEmpty { _ = try? imageTool(["detach",volume.path]) }
            throw error
        }
    }

    static func cleanup(in directory: URL, application: URL, version: String, build: Int) async {
        let fm = FileManager.default
        let parent = application.resolvingSymlinksInPath().deletingLastPathComponent().path
        guard parent == "/Applications" || parent == fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
              let files = try? fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) else { return }
        for marker in files where marker.lastPathComponent.hasSuffix(".dmg.json") {
            do {
                let target = try JSONDecoder().decode(Self.self,from:Data(contentsOf:marker))
                guard target.sha.utf8.count == 64, target.sha.allSatisfy({ "0123456789abcdef".contains($0) }),
                      marker.lastPathComponent == target.sha + ".dmg.json", target.build > 0, build >= target.build,
                      version.compare(target.version,options:.numeric) != .orderedAscending else { continue }
                let file = marker.deletingPathExtension()
                guard fm.fileExists(atPath:file.path) else { try fm.removeItem(at:marker); continue }
                guard try file.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false else { continue }
                guard try UpdatePackage.matches(file,sha:target.sha) else { continue }
                let mounts = try volumes(for:file)
                guard mounts.count <= 1 else { continue }
                if let volume = mounts.first {
                    _ = try imageTool(["detach",volume.path])
                    guard try volumes(for:file).isEmpty else { continue }
                }
                try fm.removeItem(at:file)
                try fm.removeItem(at:marker)
            } catch {
                // A busy disk stays mounted. Retry without forcing ejection on the next launch.
                continue
            }
        }
    }
}
