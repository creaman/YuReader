import SwiftUI
import PDFKit

@main @MainActor struct ReleaseWindow {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            setbuf(stdout,nil)
            let env = ProcessInfo.processInfo.environment
            precondition(Library.root.path == env["TEST_LIBRARY"])
            let reader = Reader()
            let window = NSWindow(contentRect:NSRect(x:80,y:110,width:780,height:610),
                                  styleMask:[.titled,.closable],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            let folder = URL(fileURLWithPath:env["TEST_CAPTURE"]!)
            @MainActor func pause(_ ms:Int) async { try? await Task.sleep(for:.milliseconds(ms)) }
            @MainActor func capture(_ name:String) {
                let v = window.contentView!
                let image = v.bitmapImageRepForCachingDisplay(in:v.bounds)!
                v.cacheDisplay(in:v.bounds,to:image)
                if name.hasPrefix("progress") || name == "cancelled" {
                    // Inspect the icon and text separately so a hidden label cannot pass.
                    let scale = CGFloat(image.pixelsWide) / v.bounds.width
                    func ink(_ range:Range<Int>) -> Int {
                        var count = 0
                        for x in range {
                            for y in 0..<image.pixelsHigh where (image.colorAt(x:x,y:y)?.alphaComponent ?? 0) > 0.4 {
                                count += 1
                            }
                        }
                        return count
                    }
                    let split = Int(39 * scale)
                    let icon = ink(Int(16 * scale)..<split), label = ink(split..<Int(104 * scale))
                    print("BUTTON",name,icon,label)
                    precondition(icon > 5 && label > 30)
                }
                try! image.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
            }
            window.contentView = NSHostingView(rootView:ModelSettings().environmentObject(reader))
            window.makeKeyAndOrderFront(nil)
            await pause(500)
            for mode in [NSAppearance.Name.aqua,.darkAqua] {
                window.appearance = NSAppearance(named:mode)
                for (index,page) in ModelSettings.Page.allCases.enumerated() {
                    NotificationCenter.default.post(name:Notification.Name("TestPage"),object:page)
                    await pause(350)
                    precondition(window.contentView!.bounds.size == CGSize(width:780,height:610))
                    capture((mode == .aqua ? "light":"dark")+String(index))
                }
            }
            print("PASS settings geometry and render, both appearances")
            let paper = try! Library.importPDF(URL(fileURLWithPath:CommandLine.arguments[1]))
            reader.papers = [paper]
            reader.select(paper.id)
            window.contentView = NSHostingView(rootView:ActionBar().environmentObject(reader))
            window.setContentSize(NSSize(width:640,height:48))
            await pause(250)
            let id = reader.queue.enqueue(paper.id,kind:.translation) { _ in try await Task.sleep(for:.seconds(60)) }!
            await pause(120)
            for i in 0...100 {
                if i.isMultiple(of:10) {
                    window.orderOut(nil)
                    window.appearance = NSAppearance(named:i.isMultiple(of:20) ? .aqua:.darkAqua)
                    window.contentView = NSHostingView(rootView:ActionBar().environmentObject(reader))
                    window.makeKeyAndOrderFront(nil)
                }
                reader.queue.report(id,"正在翻译中文 · 第 101–110 页 · \(i)%")
                await pause(70)
                precondition(reader.translationJob?.translationTitle == "翻译 \(i)%")
                capture("progress"+String(i))
            }
            reader.queue.cancel(id)
            await pause(400)
            precondition(reader.translationJob == nil)
            capture("cancelled")
            print("PASS 101 progress values with 11 toolbar recreations and cancellation")
            exit(0)
        }
        app.run()
    }
}
