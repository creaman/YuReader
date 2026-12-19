import SwiftUI
import PDFKit
@main @MainActor struct ScrollTests {
    static func main() async throws {
        setbuf(stdout,nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        guard Library.root.path==ProcessInfo.processInfo.environment["TEST_LIBRARY"] else {fatalError()}
        let originals=URL(fileURLWithPath:CommandLine.arguments[1])
        let pairs=URL(fileURLWithPath:CommandLine.arguments[2])
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:680),styleMask:.borderless,backing:.buffered,defer:false)
        defer {withExtendedLifetime(window){}}
        let r=Reader()
        for (i,v) in [r.sourceView,r.second].enumerated() {
            window.contentView!.addSubview(v)
            v.frame=NSRect(x:i*590,y:0,width:580,height:650)
        }
        for name in ["Adam","1609.04747"] {
            let doc=originals.appendingPathComponent("en/"+name+".pdf")
            let p=Paper(id:UUID().uuidString,title:name,pages:PDFDocument(url:doc)!.pageCount)
            let folder=pairs.appendingPathComponent(name)
            try FileManager.default.createDirectory(at:p.directory,withIntermediateDirectories:true)
            try FileManager.default.copyItem(at:doc,to:p.original)
            try FileManager.default.copyItem(at:folder.appendingPathComponent("result.mono.pdf"),to:p.translation)
            if name=="Adam" {try FileManager.default.copyItem(at:folder.appendingPathComponent("alignment.json"),to:p.alignment)}
            r.papers.append(p)
            defer {UserDefaults.standard.removeObject(forKey:p.id)}
            r.select(p.id)
            r.switchPDF(.comparison)
            r.goActive(3,fraction:0.25,in:r.sourceView)
            r.setZoom(1.3)
            try await Task.sleep(for:.milliseconds(150))
            for i in 0..<40 {
                let view=i%2==0 ? r.second:r.sourceView
                let peer=i%2==0 ? r.sourceView:r.second
                r.activate(view)
                let clip=view.documentView!.enclosingScrollView!.contentView
                var origin=clip.bounds.origin
                origin.y+=CGFloat(i%4<2 ? 55:-55)
                clip.scroll(to:origin)
                try await Task.sleep(for:.milliseconds(35))
                let src=r.position(in:view)!,dst=r.position(in:peer)!
                let expected=r.mappedFraction(src.fraction,page:src.page,reverse:view===r.second)
                if src.page != dst.page || abs(expected-dst.fraction)>=0.015 {print("DRIFT",i,r.synced,src,dst,expected)}
                precondition(src.page==dst.page && abs(expected-dst.fraction)<0.015)
                let stable=clip.bounds.origin
                try await Task.sleep(for:.milliseconds(25))
                precondition(stable==clip.bounds.origin)
            }
            r.toggleSync()
            try await Task.sleep(for:.milliseconds(100))
            r.goActive(5,fraction:0.42,in:r.second)
            let saved=r.place!
            r.sourceView.frame.size.width=445
            r.second.frame.size.width=445
            r.setZoom(1.5)
            print("RESIZE",name,saved.page,saved.other as Any,r.page,r.otherPosition as Any,r.position(in:r.second) as Any)
            precondition(saved.page==r.page && r.position(in:r.second)?.page==5)
            r.translationReady(p)
            try await Task.sleep(for:.milliseconds(120))
            precondition(r.activePage==5 && r.page==saved.page && !r.synced)
            print("SCROLL",name,r.translationMap != nil,40)
        }
    }
}
