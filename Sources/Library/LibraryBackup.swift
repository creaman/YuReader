import CryptoKit
import PDFKit

/// Only published library files cross the backup boundary. Never unpack paths from a manifest.
enum LibraryBackup {
    private static let fm = FileManager.default
    private struct Manifest: Codable, Equatable {
        let version: Int
        let hashes: [String:String]
    }
    private static var invalid: ReaderError {
        ReaderError("论文库文件缺失、已损坏或版本不支持。请使用完整的柚读备份文件夹。")
    }

    private static func check(_ url: URL, folder: Bool = false) throws {
        let info = try url.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.isDirectoryKey])
        guard info.isSymbolicLink == false, folder ? info.isDirectory == true : info.isRegularFile == true else { throw invalid }
    }

    private static func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        var hash = SHA256()
        while let bytes = try file.read(upToCount:1024*1024), !bytes.isEmpty { hash.update(data:bytes) }
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }

    private static func decode<T:Decodable>(_ type:T.Type, _ file:URL) throws -> T {
        try check(file)
        return try JSONDecoder().decode(type,from:Data(contentsOf:file))
    }

    private static func inspect(_ root:URL, version:Int = 2) throws -> Manifest {
        try check(root,folder:true)
        let papers = try decode([Paper].self,root.appendingPathComponent("papers.json"))
        let ids = Set(papers.map(\.id))
        guard !papers.isEmpty, ids.count == papers.count else { throw invalid }
        var names = ["papers.json"]
        let subscriptions = root.appendingPathComponent(TopicArchive.filename)
        if fm.fileExists(atPath:subscriptions.path) {
            let archive = try decode(TopicArchive.self,subscriptions)
            guard version == 2, Set(archive.topics.map(\.id)).count == archive.topics.count else { throw invalid }
            names.append(TopicArchive.filename)
        }
        let groups = root.appendingPathComponent("collections.json")
        if fm.fileExists(atPath:groups.path) {
            let library = try decode(Organizer.self,groups)
            guard Set(library.groups.map(\.id)).count == library.groups.count,
                  Set(library.later ?? []).isSubset(of:ids), Set(library.later ?? []).count == (library.later ?? []).count,
                  library.stars.isSubset(of:ids), library.groups.allSatisfy({$0.members.isSubset(of:ids)}) else {throw invalid}
            names.append("collections.json")
        }
        for item in papers {
            guard item.id.utf8.count == 64, item.id.allSatisfy({"0123456789abcdef".contains($0)}), item.pages > 0 else { throw invalid }
            let folder = root.appendingPathComponent(item.id)
            try check(folder,folder:true)
            for name in try fm.contentsOfDirectory(atPath:folder.path) {
                let url = folder.appendingPathComponent(name)
                try autoreleasepool {
                    switch name {
                    case "source.pdf","translated.pdf":
                        try check(url)
                        guard let pdf = PDFDocument(url:url), !pdf.isLocked, pdf.pageCount == item.pages else {throw invalid}
                    case "metadata.json": _ = try decode(PaperMetadata.self,url)
                    case "translation-map.json": _ = try decode(ParagraphMap.self,url)
                    case "quick.json","notes.json":
                        try check(url)
                        _ = try Note.read(url,pages:item.pages,quick:name == "quick.json")
                    default:
                        guard name.range(of:#"^Highlights(-[a-f0-9]{64})?\.json(\.backup|\.draft)?$"#,options:.regularExpression) != nil else {return}
                        try check(url)
                        if name.hasSuffix(".json") { _ = try AnnotationStore.read(url,pages:item.pages) }
                    }
                    names.append(item.id+"/"+name)
                }
            }
        }
        var hashes = [String:String]()
        for name in names { hashes[name] = try digest(root.appendingPathComponent(name)) }
        for id in ids where hashes[id+"/source.pdf"] != id { throw invalid }
        return Manifest(version:version,hashes:hashes)
    }

    private static func copy(_ manifest:Manifest, from source:URL, to stage:URL) throws {
        for path in manifest.hashes.keys {
            let file = source.appendingPathComponent(path)
            let target = stage.appendingPathComponent(path)
            try check(file)
            try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try fm.copyItem(at:file,to:target)
        }
        guard try inspect(stage,version:manifest.version) == manifest else { throw invalid }
    }

    private static func staging(in parent:URL) throws -> URL {
        let stage = parent.appendingPathComponent("YuReader-"+UUID().uuidString)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        return stage
    }

    static func export(_ papers:URL, into parent:URL) throws -> URL {
        let home = papers.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let directory = parent.resolvingSymlinksInPath().standardizedFileURL.path
        guard directory != home, !directory.hasPrefix(home+"/") else {throw ReaderError("请在应用数据目录之外选择备份位置。")}
        let manifest = try inspect(papers)
        let stage = try staging(in:parent)
        defer { try? fm.removeItem(at:stage) }
        try copy(manifest,from:papers,to:stage)
        try Library.save(manifest,to:stage.appendingPathComponent("manifest.json"))
        let stamp = Date().ISO8601Format().replacingOccurrences(of:":",with:"-")
        let output = parent.appendingPathComponent("柚读备份 "+stamp+" "+UUID().uuidString.prefix(4))
        try fm.moveItem(at:stage,to:output)
        return output
    }

    static func checkBackupFolder(_ backup:URL) throws {
        let file = backup.appendingPathComponent("manifest.json")
        guard fm.fileExists(atPath:file.path) else {
            throw ReaderError("请选择包含 manifest.json 的「柚读备份」文件夹。")
        }
        try check(backup,folder:true)
        try check(file)
    }

    /// Exchange on one volume so an interruption cannot leave the current catalog half replaced.
    static func restore(_ backup:URL, to papers:URL) throws -> URL? {
        try checkBackupFolder(backup)
        let manifest:Manifest
        let actual:Manifest
        do {
            manifest = try decode(Manifest.self,backup.appendingPathComponent("manifest.json"))
            guard [1,2].contains(manifest.version) else {throw invalid}
            actual = try inspect(backup,version:manifest.version)
        } catch is DecodingError {throw invalid}
          catch let error as CocoaError where error.code == .fileReadNoSuchFile {throw invalid}
        guard manifest == actual else { throw invalid }
        let parent = papers.deletingLastPathComponent()
        try fm.createDirectory(at:parent,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let stage = try staging(in:parent)
        do {
            try copy(actual,from:backup,to:stage)
            if fm.fileExists(atPath:papers.path) {
                try check(papers,folder:true)
                let existing = papers.appendingPathComponent(TopicArchive.filename)
                if manifest.version == 1, fm.fileExists(atPath:existing.path) {
                    try check(existing)
                    try fm.copyItem(at:existing,to:stage.appendingPathComponent(TopicArchive.filename))
                }
                guard renamex_np(stage.path,papers.path,UInt32(RENAME_SWAP)) == 0 else {
                    throw ReaderError("无法安全替换论文库，原库已保留。")
                }
                return stage
            }
            try fm.moveItem(at:stage,to:papers)
            return nil
        } catch {
            try? fm.removeItem(at:stage)
            throw error
        }
    }
}
