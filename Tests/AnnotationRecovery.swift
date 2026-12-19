import PDFKit
import Darwin

@main @MainActor struct AnnotationRecovery {
    static func sample(_ lines:[String])->PDFDocument {
        let data=NSMutableData()
        var box=CGRect(x:0,y:0,width:520,height:740)
        let context=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&box,nil)!
        context.beginPDFPage(nil)
        let old=NSGraphicsContext.current
        NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:false)
        for (i,line) in lines.enumerated() {
            (line as NSString).draw(at:CGPoint(x:50,y:610-i*54),withAttributes:[.font:NSFont.systemFont(ofSize:14)])
        }
        NSGraphicsContext.current=old
        context.endPDFPage()
        context.closePDF()
        return PDFDocument(data:data as Data)!
    }
    static func main() throws {
        setbuf(stdout,nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        precondition(Library.root.path==ProcessInfo.processInfo.environment["TEST_LIBRARY"])
        let phrase="A unique sentence about gradient descent"
        let original=sample([phrase]),page=original.page(at:0)!
        var mark=TextHighlight(page.selection(for:NSRange(location:0,length:phrase.utf16.count))!,in:original)!
        mark.note="old"
        if CommandLine.arguments.last=="kill" {
            let folder=Library.root
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let file=folder.appendingPathComponent("test.json")
            try AnnotationStore.save([mark],to:file)
            let draft=AnnotationStore.Draft(id:mark.id,before:mark.note,text:"已输入但未提交的备注")
            try Library.save(draft,to:AnnotationStore.draft(file))
            kill(getpid(),SIGKILL)
            exit(2)
        }
        let file=Library.root.appendingPathComponent("test.json")
        let records=try AnnotationStore.load(file,document:original,translated:false){print($0)}
        precondition(records.first?.note=="已输入但未提交的备注")
        precondition(!FileManager.default.fileExists(atPath:AnnotationStore.draft(file).path))
        let moved=sample(["An inserted heading",phrase])
        let updated=AnnotationStore.relocate(mark,in:moved)!
        precondition(updated.note==mark.note && updated.id==mark.id && abs(updated.lines[0].rect.minY-mark.lines[0].rect.minY)>40)
        precondition(AnnotationStore.relocate(mark,in:sample([phrase,phrase]))==nil)
        precondition(AnnotationStore.relocate(mark,in:sample(["different text"]))==nil)
        print("PASS moved duplicate missing")
    }
}
