import PDFKit
import CryptoKit

@main struct BackupTests {
    static func main() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? fm.removeItem(at:base)}
        let source = base.appendingPathComponent("App/Papers")
        let destination = base.appendingPathComponent("Second/Papers")
        let fixtures = URL(fileURLWithPath:CommandLine.arguments[1])
        var rows = [Paper]()
        for dir in try fm.contentsOfDirectory(at:fixtures,includingPropertiesForKeys:nil) {
            let original = dir.appendingPathComponent("paper.pdf")
            guard let doc = PDFDocument(url:original) else {continue}
            let bytes = try Data(contentsOf:original)
            let id = SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
            let paper = Paper(id:id,title:dir.lastPathComponent,pages:doc.pageCount)
            rows.append(paper)
            let folder = source.appendingPathComponent(id)
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            try bytes.write(to:folder.appendingPathComponent("source.pdf"))
            let zh = dir.appendingPathComponent("zh.pdf")
            let translated = fm.fileExists(atPath:zh.path) ? try Data(contentsOf:zh) : bytes
            try translated.write(to:folder.appendingPathComponent("translated.pdf"))
            if translated != bytes { print("Testing translated PDF",paper.title) }
            try Library.save(PaperMetadata(originalFilename:"paper.pdf",importedAt:Date()),to:folder.appendingPathComponent("metadata.json"))
            for (from,to) in [("quick.notes.json","quick.json"),("deep.notes.json","notes.json")] {
                try fm.copyItem(at:dir.appendingPathComponent(from),to:folder.appendingPathComponent(to))
            }
            let selection = doc.findString("the",withOptions:.caseInsensitive).first!
            var mark = TextHighlight(selection,in:doc)!
            mark.note = "测试备注"
            try AnnotationStore.save([mark],to:folder.appendingPathComponent("Highlights.json"))
            try Data("private".utf8).write(to:folder.appendingPathComponent("device.key"))
        }
        precondition(!rows.isEmpty)
        let id = rows[0].id
        try Library.save(rows,to:source.appendingPathComponent("papers.json"))
        try Library.save(Organizer(groups:[Shelf(name:"测试",members:[id])],stars:[id],later:[id]),to:source.appendingPathComponent("collections.json"))
        let subscriptions = source.appendingPathComponent(TopicArchive.filename)
        try Library.save(TopicArchive(topics:[ResearchTopic(name:"Test",field:.title,term:"test")],seen:["123"]),to:subscriptions)
        let quickFile = source.appendingPathComponent(id+"/quick.json")
        let intact = try Data(contentsOf:quickFile)
        var bad = try JSONDecoder().decode([Note].self,from:intact)
        bad[0].passages[0].illustrations = [Illustration(page:0,id:"F1",box:[],read:"",rows:nil)]
        try Library.save(bad,to:quickFile)
        do { _ = try LibraryBackup.export(source,into:base); fatalError("Invalid figure accepted") }
        catch { precondition(fm.fileExists(atPath:quickFile.path)) }
        try intact.write(to:quickFile,options:.atomic)
        print("PASS malformed illustration rejected before backup")
        let backup = try LibraryBackup.export(source,into:base)
        let empty = try LibraryBackup.restore(backup,to:destination)
        precondition(empty == nil)
        let old = try LibraryBackup.restore(backup,to:destination)!
        for paper in rows {
            precondition(fm.contentsEqual(atPath:source.appendingPathComponent(paper.id+"/translated.pdf").path,andPath:destination.appendingPathComponent(paper.id+"/translated.pdf").path))
        }
        for file in ["papers.json","collections.json",TopicArchive.filename,id+"/Highlights.json",id+"/metadata.json",id+"/source.pdf",id+"/translated.pdf",id+"/quick.json",id+"/notes.json"] {
            for root in [old,destination] {
                precondition(fm.contentsEqual(atPath:source.appendingPathComponent(file).path,andPath:root.appendingPathComponent(file).path))
            }
        }
        precondition(!fm.fileExists(atPath:backup.appendingPathComponent(id+"/device.key").path))
        print("PASS",rows.count,"papers, empty restore, replacement, retained copy, exclusions")
        let file = backup.appendingPathComponent(id+"/quick.json")
        let original = source.appendingPathComponent(id+"/quick.json")
        func reject() {
            do { _ = try LibraryBackup.restore(backup,to:destination); fatalError("bad backup accepted") }
            catch {precondition(fm.contentsEqual(atPath:original.path,andPath:destination.appendingPathComponent(id+"/quick.json").path))}
        }
        let archived = backup.appendingPathComponent(TopicArchive.filename)
        try Library.save(TopicArchive(),to:archived)
        reject()
        try fm.removeItem(at:archived)
        let manifest = backup.appendingPathComponent("manifest.json")
        let modern = try Data(contentsOf:manifest)
        var legacy = try JSONSerialization.jsonObject(with:modern) as! [String:Any]
        legacy["version"] = 1
        var hashes = legacy["hashes"] as! [String:String]
        hashes.removeValue(forKey:TopicArchive.filename)
        legacy["hashes"] = hashes
        try JSONSerialization.data(withJSONObject:legacy).write(to:manifest)
        _ = try LibraryBackup.restore(backup,to:destination)
        precondition(fm.contentsEqual(atPath:subscriptions.path,andPath:destination.appendingPathComponent(TopicArchive.filename).path))
        print("PASS subscriptions, tamper rejection, 1.0 restore preserves follows")
        try modern.write(to:manifest)
        try fm.copyItem(at:subscriptions,to:archived)
        try Data("[]".utf8).write(to:file)
        reject()
        try fm.removeItem(at:file)
        reject()
        try fm.createSymbolicLink(at:file,withDestinationURL:original)
        reject()
        try fm.removeItem(at:file)
        try fm.copyItem(at:original,to:file)
        try Library.save([rows[0],rows[0]],to:backup.appendingPathComponent("papers.json"))
        reject()
        print("PASS tamper, missing file, symlink, duplicate ID, current library unchanged")
    }
}
