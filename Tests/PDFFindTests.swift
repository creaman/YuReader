import SwiftUI
import PDFKit

@main @MainActor struct PDFFindTests {
    struct Item:Decodable {let file,hash:String;let scan:Bool}
    static func ms()->Double {ProcessInfo.processInfo.systemUptime*1000}
    static func main() async throws {
        setbuf(stdout,nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        guard Library.root.path==ProcessInfo.processInfo.environment["TEST_LIBRARY"] else {fatalError()}
        let dir=URL(fileURLWithPath:CommandLine.arguments[1])
        let pairs=URL(fileURLWithPath:CommandLine.arguments[2])
        let list=try JSONDecoder().decode([Item].self,from:Data(contentsOf:dir.appendingPathComponent("manifest.json")))
        let r=Reader(),f=r.find
        r.add(list.map{dir.appendingPathComponent($0.file)},to:"all")
        await r.importTask?.value
        r.clearSelection()
        precondition(r.papers.count==30)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        for (i,v) in [r.sourceView,r.second].enumerated() {
            window.contentView!.addSubview(v)
            v.frame=NSRect(x:i*590,y:0,width:580,height:650)
        }
        defer {withExtendedLifetime(window){}}
        var last=ms(),maxGap=0.0
        let heartbeat=Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for:.milliseconds(20))
                let t=ms();maxGap=max(maxGap,t-last);if t-last>300 {print("GAP",t-last,r.page)};last=t
            }
        }
        defer {heartbeat.cancel()}
        var first=[Double](),jumps=[Double](),en=0,zh=0,both=0,maps=0,paired=0
        func check(_ p:Paper,_ scope:PDFScope,_ right:Bool,_ seed:Int,_ category:String) async throws {
            let view=right ? r.second:r.sourceView
            let doc=view.document!
            var token="",page=0,expected=NSRange()
            let pattern=category=="ZH" || right ? "[一-龥]{2,5}":"[A-Za-z]{5,14}"
            for n in 0..<doc.pageCount {
                page=(seed+n)%doc.pageCount
                let text=doc.page(at:page)?.string ?? ""
                if let range=text.range(of:pattern,options:.regularExpression) {
                    token=String(text[range]);expected=NSRange(range,in:text);break
                }
            }
            precondition(!token.isEmpty)
            f.query=token; f.scope=scope
            let start=ms()
            f.search(p)
            while f.running && f.results.isEmpty {try await Task.sleep(for:.milliseconds(2))}
            first.append(ms()-start)
            while f.running {try await Task.sleep(for:.milliseconds(3))}
            guard let index=f.results.firstIndex(where:{$0.page==page && $0.translated==right && $0.range==expected}) else {
                fatalError("missing \(token) at \(page) / \(scope) \(expected)")
            }
            if scope == .both {
                for (a,b) in zip(f.results,f.results.dropFirst()) {
                    precondition(a.page<b.page || (a.page==b.page && (!a.translated || b.translated)))
                }
            } else {precondition(f.results.allSatisfy{$0.translated==right})}
            let other=right ? r.sourceView:r.second
            let old=r.position(in:other)
            let t=ms()
            f.jump(index,in:r)
            jumps.append(ms()-t)
            let target=doc.page(at:page)!
            guard let selection=view.highlightedSelections?.first,selection.pages.first===target,
                  selection.string==token,view.bounds.intersects(view.convert(selection.bounds(for:target),from:target)) else {
                fatalError("highlight \(token) page \(page) \(String(describing:view.highlightedSelections?.first?.string))")
            }
            if r.dual && !r.synced,let old,let now=r.position(in:other) {
                precondition(now.page==old.page && abs(now.fraction-old.fraction)<0.015)
            }
            if category=="EN" && seed==0 {
                let current=view.currentSelection
                r.reveal(Citation(page:page,quote:nil,rect:nil,start:0,end:0))
                let reference=view.highlightedSelections?.first
                f.close()
                precondition(reference != nil && view.highlightedSelections?.first === reference && view.currentSelection === current)
                view.highlightedSelections=nil
            }
            print("CASE",category,p.id,page,right,token,first.last!,jumps.last!)
            f.close()
            precondition(view.highlightedSelections?.isEmpty != false)
        }
        for (i,item) in list.enumerated() {
            let p=r.papers.first{$0.id==item.hash}!
            let folder=pairs.appendingPathComponent((item.file as NSString).lastPathComponent).deletingPathExtension()
            let url=folder.appendingPathComponent("result.mono.pdf")
            if FileManager.default.fileExists(atPath:url.path) {
                try FileManager.default.copyItem(at:url,to:p.translation)
                let map=folder.appendingPathComponent("alignment.json")
                if FileManager.default.fileExists(atPath:map.path) {try FileManager.default.copyItem(at:map,to:p.alignment)}
            }
            r.select(p.id)
            r.layoutPDFs()
            precondition(r.current==p.id && f.results.isEmpty && !f.visible)
            if item.scan {
                f.scope = .original;f.query="test";f.search(p)
                while f.running {try await Task.sleep(for:.milliseconds(4))}
                print("SCAN",p.id,f.message)
                precondition(f.message.contains("没有") && f.results.isEmpty)
            } else if item.file.hasPrefix("zh/") {
                for j in 0..<(i==22 ? 4:3) {try await check(p,.original,false,j,"ZH");zh+=1}
            } else {
                for j in 0..<(i<5 ? 2:1) {try await check(p,.original,false,j,"EN");en+=1}
            }
            if p.translated {
                paired+=1
                r.switchPDF(.comparison);r.layoutPDFs()
                if r.translationMap != nil {maps+=1}
                precondition(r.dual)
                r.toggleSync()
                r.goActive(1,in:r.sourceView)
                try await check(p,.both,true,2,"BOTH");both+=1
                let saved=r.place!
                r.goActive(3,in:r.second)
                r.navigate(forward:false)
                precondition(r.place==saved)
                r.navigate(forward:true)
                precondition(r.activePage==3 && r.page==1)
                r.toggleSync()
                r.layoutPDFs()
                print("SYNC",p.id,r.page,r.position(in:r.second) as Any,r.position(in:r.sourceView) as Any)
                precondition(r.page==3 && r.position(in:r.second)?.page==3 && r.position(in:r.sourceView)?.page==3)
                if paired<=2 {try await check(p,.both,false,3,"BOTH");both+=1}
                r.activate(r.second)
                r.toggleSync()
                r.goActive(2,in:r.sourceView)
                r.toggleSync();r.layoutPDFs()
                precondition(r.page==2)
            }
            print("PAPER",p.id,p.translated)
            await Task.yield()
        }
        print("TOTAL",en,zh,both,paired)
        precondition(en==25 && zh==25 && both==20 && paired==18)
        for (kind,tests) in [
            ("WIDTH",[("ＡＢｃ","abc"),("café","CAFE"),("甲　乙","甲乙"),("1  2","１ ２"),("A\tB","a b")]),
            ("BREAK",[("self-\nattention","self-attention"),("模\n型","模型"),("large\nlanguage","large language"),("in\u{AD}put","input"),("long-\r\n context","long-context")])
        ] {
            var ok=0
            for prefix in ["","📄 ","节 1. "] {
                for (s,q) in tests {
                    let hits=PDFTextMatch.scan(prefix+s,page:0,query:q)
                    if hits.count==1 && hits[0].range==NSRange(location:prefix.utf16.count,length:s.utf16.count) {ok+=1}
                }
            }
            print("SPECIAL",kind,ok)
            precondition(ok>=14)
        }
        for q in ["(",")","$","*","π","α","[","]","?"] {
            precondition(PDFTextMatch.scan("x"+q,page:0,query:q).count==1)
            precondition(PDFTextMatch.scan("xyz",page:0,query:q).isEmpty)
        }
        print("PASS 18 literal checks + two scans")
        let benchmark=Paper(id:"performance",title:"100 pages",pages:100)
        try FileManager.default.createDirectory(at:benchmark.directory,withIntermediateDirectories:true)
        await Task.detached {
        let pdf=PDFDocument()
        for name in ["Language","Planck"] {
            let doc=PDFDocument(url:dir.appendingPathComponent("en/"+name+".pdf"))!
            for i in 0..<doc.pageCount where pdf.pageCount<100 {pdf.insert(doc.page(at:i)!.copy() as! PDFPage,at:pdf.pageCount)}
        }
        precondition(pdf.pageCount==100 && pdf.write(to:benchmark.original))
        }.value
        f.scope = .original;f.query="the";f.search(benchmark)
        try await Task.sleep(for:.milliseconds(165))
        let oldWorker=f.worker
        let cancel=ms()
        f.query="NO_SUCH_RESULT_81";f.search(benchmark)
        await oldWorker?.value
        let delay=ms()-cancel
        while f.running {try await Task.sleep(for:.milliseconds(3))}
        precondition(f.results.isEmpty)
        let start=ms()
        f.query="the";f.search(benchmark)
        while f.running {try await Task.sleep(for:.milliseconds(3))}
        let duration=ms()-start
        precondition(!f.results.isEmpty)
        print("METRICS",paired,maps,first.max()!,jumps.sorted()[66],duration,delay,maxGap,f.results.count)
        precondition(first.max()!<=500 && jumps.sorted()[66]<=200 && duration<=3000 && delay<=250 && maxGap<1000)
    }
}
