import SwiftUI
import PDFKit
import CryptoKit

@main struct LocalImportTests {
    struct Item:Decodable {
        let file,hash:String
        let n:Int
    }
    @MainActor static func main() async throws {
        setbuf(stdout,nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        guard Library.root.path == ProcessInfo.processInfo.environment["TEST_LIBRARY"] else {fatalError()}
        var local = PaperMetadata(originalFilename: "local.pdf", importedAt: Date())
        local.title = .init(text: "自定标题", source: .manual)
        local.doi = .init(text: "", source: .manual)
        let publication = ArxivPaper(id: "1412.6980v9", title: "Adam", abstract: "Summary",
                                     category: "", published: "2014", updated: "", authors: ["A"], doi: "10.1234/example")
        publication.merge(into: &local)
        precondition(local.title?.text == "自定标题" && local.doi?.text == "")
        precondition(local.downloadedID == publication.id && local.abstract?.text == "Summary")
        try publication.checkIdentity(of: local)
        local.downloadedID = "1412.6980v8"
        do {
            try publication.checkIdentity(of: local)
            fatalError("Identical bytes must not overwrite another version")
        } catch is ReaderError {}
        print("PASS manual metadata and conflicting version protection")
        let folder=URL(fileURLWithPath:CommandLine.arguments[1])
        let set=try JSONDecoder().decode([Item].self,from:Data(contentsOf:folder.appendingPathComponent("manifest.json")))
        precondition(set.count==30 && Set(set.map(\.hash)).count==30)
        let files=set.map{folder.appendingPathComponent($0.file)}
        let fm=FileManager.default
        let first=CommandLine.arguments.last=="import"
        if first {precondition(!fm.fileExists(atPath:Library.root.path))}
        UserDefaults.standard.set(false,forKey:"chat.auto")
        let reader=Reader()
        if first {
            var last=ProcessInfo.processInfo.systemUptime, peak=0.0, beats=0
            let heartbeat=Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.milliseconds(50))
                    let t=ProcessInfo.processInfo.systemUptime
                    peak=max(peak,t-last);last=t;beats+=1
                }
            }
            let start=Date()
            reader.add(files,to:"all")
            await reader.importTask?.value
            let finish=Date()
            heartbeat.cancel()
            await heartbeat.value
            print("RESULT",reader.papers.count,finish.timeIntervalSince(start),peak,beats)
            precondition(beats>0 && peak<1)
            print(reader.notice?.message ?? "",reader.notice?.details ?? "")
            precondition(reader.papers.count==set.count && reader.queue.jobs.isEmpty && reader.original != nil)
            for (i,item) in set.enumerated() {
                guard let p=reader.papers.first(where:{$0.id==item.hash}),let m=try MetadataStore.load(p) else {fatalError(item.file)}
                precondition(m.originalFilename==files[i].lastPathComponent && p.pages==item.n && m.importedAt>=start && m.importedAt<=finish)
                precondition(p.title==(m.title?.text ?? files[i].deletingPathExtension().lastPathComponent))
                precondition(fm.contentsEqual(atPath:p.original.path,andPath:files[i].path))
                try fm.copyItem(at:p.metadataURL,to:Library.root.appendingPathComponent(item.hash+".json"))
            }
            print("PASS originals, title, page counts, filename, timestamps, isolated import")
            return
        }
        precondition(reader.papers.count==set.count)
        for p in reader.papers {
            let snapshot=try Data(contentsOf:Library.root.appendingPathComponent(p.id+".json"))
            let m=try JSONDecoder().decode(PaperMetadata.self,from:snapshot)
            let current=try MetadataStore.load(p)
            precondition(current==m)
            try MetadataStore.update(p) { record in record.title = .init(text:"人工确认",source:.manual) }
            MetadataStore.supplement(p,page:ParsedPage(text:"A different title for the test\nAbstract\nSome sample body text for this metadata test with a known DOI: 10.1234/abc"))
        }
        let copy=Library.root.appendingPathComponent("renamed.pdf")
        try fm.copyItem(at:files[0],to:copy)
        reader.add([copy]+files,to:"all")
        await reader.importTask?.value
        precondition(reader.papers.count==set.count && reader.queue.jobs.isEmpty)
        for p in reader.papers {
            let original=try JSONDecoder().decode(PaperMetadata.self,from:Data(contentsOf:Library.root.appendingPathComponent(p.id+".json")))
            let m=try MetadataStore.load(p)!
            precondition(m.title?.text=="人工确认" && m.title?.source == .manual && m.doi?.text==(original.doi?.text ?? "10.1234/abc"))
            precondition(m.originalFilename==original.originalFilename && m.importedAt==original.importedAt)
        }
        print("PASS process restart, duplicate names, manual edits and parsed supplements",reader.papers.count)
        let damaged=reader.papers[0]
        let broken=Data("{".utf8)
        try broken.write(to:damaged.metadataURL,options:.atomic)
        do { _=try Library.importPDF(damaged.original);fatalError("overwrote invalid data") } catch {}
        precondition((try? Data(contentsOf:damaged.metadataURL))==broken)
        print("PASS malformed metadata preserved")
    }
}
