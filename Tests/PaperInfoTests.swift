import SwiftUI
import PDFKit
import CryptoKit

@main struct PaperInfoTests {
    struct Item:Decodable {
        let file,hash:String
        let n:Int
    }
    @MainActor static func main() async throws {
        setbuf(stdout,nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        guard Library.root.path == ProcessInfo.processInfo.environment["TEST_LIBRARY"] else {fatalError()}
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
            let clipboard=NSPasteboard.withUniqueName()
            defer {clipboard.releaseGlobally()}
            let firstPaper=reader.papers[0]
            reader.select(firstPaper.id)
            let saved=reader.place
            func matches(_ text:String,_ p:Paper) -> Bool {
                reader.search=text
                return reader.libraryResults.contains(where:{$0.id==p.id})
            }
            for (i,p) in reader.papers.enumerated() {
                let m=try MetadataStore.load(p)!
                precondition(reader.summaries[p.id]?.caption.isEmpty==false)
                precondition(matches(p.title,p) && matches(m.originalFilename,p))
                reader.openInfo(p)
                var draft=reader.infoDraft!
                precondition(draft.id==p.id && reader.place==saved)
                if i==0 {
                    for style in [NSAppearance.Name.aqua,.darkAqua] {
                        let view=NSHostingView(rootView:PaperInfoView(draft:draft).environmentObject(reader))
                        view.appearance=NSAppearance(named:style)
                        precondition(view.fittingSize==NSSize(width:550,height:558))
                        print("STYLE",style.rawValue,view.fittingSize)
                    }
                }
                draft.title="取消的内容"
                reader.infoDraft=nil
                precondition((try? MetadataStore.load(p))==m)
                reader.openInfo(p)
                draft=reader.infoDraft!
                let enriched=try await draft.extract()
                _=draft.supplement(from:enriched)
                precondition(draft.title==p.title)
                for (kind,v) in [(IdentifierKind.doi,m.doi?.text),(.arxiv,m.arxiv?.text)] {
                    guard let id=v else {continue}
                    let url=kind.url(id)!
                    precondition(url.absoluteString==(kind == .doi ? "https://doi.org/":"https://arxiv.org/abs/")+id)
                    precondition(kind.copy(id,to:clipboard) && clipboard.string(forType:.string)==id)
                    precondition(matches(url.absoluteString,p))
                    print("LINK",kind.label,p.id)
                }
                draft.title="验证标题 \(i) "+p.title
                draft.authors="李明, García \(i)"
                draft.venue="示例会议 \(i)"
                draft.year="2024"
                draft.doi="https://doi.org/10.1234/alpha.\(i)"
                draft.arxiv="https://arxiv.org/pdf/2312.\(10000+i)v2.pdf"
                draft.abstract="本地测试摘要 \(i)"
                try reader.saveInfo(draft)
                reader.infoDraft=nil
                for word in [draft.title,"garcia 2024","示例会议","李明","2024",draft.doi,draft.arxiv,m.originalFilename] {
                    precondition(matches(word,p),word)
                }
                precondition(reader.place==saved && reader.summaries[p.id]?.caption=="李明 等 · 2024 · 示例会议 \(i)")
                print("EDIT",i,p.id)
            }
            let p=reader.papers[0]
            let old=try MetadataStore.load(p)!
            for (field,value) in [(\InfoDraft.title,"  "),(\.year,"202x"),(\.arxiv,"https://other.org/2312.12345"),(\.doi,"javascript:alert(1)")] {
                var draft=InfoDraft(p,old)
                draft[keyPath:field]=value
                do {try reader.saveInfo(draft);fatalError("Invalid field accepted")} catch {}
                precondition((try? MetadataStore.load(p))==old)
            }
            var clear=InfoDraft(p,old)
            clear.venue=""
            try reader.saveInfo(clear)
            MetadataStore.supplement(p,page:ParsedPage(text:"Published as a conference paper at Test 2025"))
            precondition((try? MetadataStore.load(p))?.venue?.text=="")
            reader.organizer.groups=[Shelf(id:"test",name:"Test",members:[p.id])]
            reader.changeScope("test")
            reader.search="garcia"
            precondition(reader.libraryResults.map(\.id)==[p.id])
            reader.search="no-match-xyz"
            precondition(reader.libraryResults.isEmpty && reader.place==saved)
            print("PASS validation, clearing, grouped search and unchanged selection")
            reader.changeScope("all")
            reader.remember()
        } else {
            precondition(reader.papers.count==30)
            reader.add(files,to:"all")
            await reader.importTask?.value
            precondition(reader.papers.count==30)
            for (i,p) in reader.papers.enumerated() {
                let m=try MetadataStore.load(p)!
                let before=try JSONDecoder().decode(PaperMetadata.self,from:Data(contentsOf:Library.root.appendingPathComponent(p.id+".json")))
                precondition(m.importedAt==before.importedAt && m.originalFilename==before.originalFilename)
                precondition(m.title?.text==p.title && p.title.hasPrefix("验证标题 \(i) "))
                precondition(m.authors?.text=="李明, García \(i)" && m.year?.text=="2024" && m.abstract?.text=="本地测试摘要 \(i)")
                precondition(m.venue?.text==(i==0 ? "":"示例会议 \(i)"))
                precondition(m.arxiv?.text=="2312.\(10000+i)v2" && m.doi?.text=="10.1234/alpha.\(i)")
                let hash=SHA256.hash(data:try Data(contentsOf:p.original)).map{String(format:"%02x",$0)}.joined()
                precondition(hash==p.id)
                print("RESTORE",i,p.id)
            }
            print("PASS restart, reimport, preserved PDF bytes and seven fields")
        }
    }
}
