import SwiftUI
import PDFKit
import Darwin
func rss()->UInt64 {
    var info=mach_task_basic_info()
    var n=mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/4)
    let code=withUnsafeMutablePointer(to:&info) { ptr in
        ptr.withMemoryRebound(to:integer_t.self,capacity:Int(n)) { task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&n) }
    }
    precondition(code==KERN_SUCCESS)
    return info.resident_size
}
@main struct Soak {
 @MainActor static func main() {
    let app=NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        do { try await run(); exit(0) }
        catch { print(error); exit(1) }
    }
    app.run()
 }
 @MainActor static func run() async throws {
    setbuf(stdout,nil)
    let start=ProcessInfo.processInfo.systemUptime
    let duration=Double(CommandLine.arguments[1])!
    let reader=Reader()
    reader.prefs.addService(.openAI)
    reader.prefs.connections[0].sealedKey = Data([1])
    for (index,path) in CommandLine.arguments.dropFirst(2).enumerated() {
        let key=String(index)
        let src=URL(fileURLWithPath:path)
        let pdf=src.appendingPathComponent("paper.pdf")
        let paper=Paper(id:key,title:key,pages:PDFDocument(url:pdf)!.pageCount)
        try FileManager.default.createDirectory(at:paper.directory,withIntermediateDirectories:true)
        for (name,target) in [("paper.pdf",paper.original),("paper.pdf",paper.translation),("quick.notes.json",paper.brief),("deep.notes.json",paper.notes)] {
            try FileManager.default.copyItem(at:src.appendingPathComponent(name),to:target)
        }
        let doc=PDFDocument(url:paper.original)!
        let first=doc.page(at:0)!
        let span=first.selection(for:NSRange(location:0,length:min(first.numberOfCharacters,80)))!
        let mark=TextHighlight(span,in:doc)!
        try Library.save([mark],to:paper.directory.appendingPathComponent("Highlights.json"))
        reader.papers.append(paper)
    }
    reader.sourceView.frame=NSRect(x:0,y:0,width:580,height:640)
    reader.second.frame=reader.sourceView.frame
    let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1160,height:640),styleMask:.borderless,backing:.buffered,defer:false)
    window.contentView!.addSubview(reader.sourceView)
    window.contentView!.addSubview(reader.second)
    reader.second.frame.origin.x=580
    defer { withExtendedLifetime(window) {} }
    let docs=NSHashTable<PDFDocument>.weakObjects()
    var i=0
    while true {
        CATransaction.flush()
        let sec=ProcessInfo.processInfo.systemUptime-start
        precondition(rss()<3000000000)
        if i%10==0 || i>=200 && sec>=duration {
            print("SAMPLE",Int(sec),i,rss(),autoreleasepool { docs.allObjects.count },reader.clips.count,Date().timeIntervalSince1970)
        }
        if i>=200 && sec>=duration {break}
        autoreleasepool {
            let doc=reader.papers[i%4]
            reader.select(doc.id)
            precondition(reader.sourceView.highlights.records.count==1)
            docs.add(reader.original!)
            reader.switchPDF(ReadingMode.allCases[i%3])
            reader.selectArticle(i%2==0)
            reader.go(i%doc.pages,fraction:0.35)
            reader.setZoom(1+CGFloat(i%3)*0.1)
            reader.toggleChat();reader.toggleChat()
            reader.layoutPDFs()
            precondition(reader.current==doc.id && reader.complete && reader.available && !reader.asking)
            precondition(reader.clips.count<=2 && reader.trail.past.count<=100 && reader.mode==ReadingMode.allCases[i%3])
        }
        i+=1
        try await Task.sleep(for:.milliseconds(i<200 ? 35:5000))
    }
    let current=reader.paper!
    // The translated copy has no alignment map. A source rectangle must not
    // turn into a highlighted claim in a differently typeset document.
    if let topic=reader.notes.firstIndex(where:{ !$0.passages.isEmpty }),
       let refs=reader.notes[topic].passages[0].anchors,
       let index=refs.firstIndex(where:{ $0.rect != nil }) {
        reader.showEvidence(topic,part:0,reference:index,language:3)
        precondition(reader.chinese && reader.page==refs[index].page)
        precondition(reader.pdf.highlightedSelections?.isEmpty ?? true)
        print("PASS translated reference without alignment")
    }
    reader.switchPDF(.comparison)
    let previous=reader.second.document!
    try Data(contentsOf:current.original).write(to:current.translation,options:.atomic)
    reader.translationReady(current)
    precondition(reader.second.document != nil && reader.second.document !== previous)
    reader.clearSelection()
    precondition(reader.clips.isEmpty && reader.sourceView.document==nil && reader.second.document==nil)
    print("DONE",i,rss())
 }
}
