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
            reader.prefs.addService(.openAI)
            reader.prefs.connections[0].address = "https://gateway.example.com/v1"
            window.contentView = NSHostingView(rootView:ModelSettings().environmentObject(reader))
            await pause(500)
            for mode in [NSAppearance.Name.aqua,.darkAqua] {
                window.appearance = NSAppearance(named:mode)
                for page in [ModelSettings.Page.services,.roles] {
                    NotificationCenter.default.post(name:Notification.Name("TestPage"),object:page)
                    await pause(350)
                    capture((mode == .aqua ? "light":"dark") + (page == .services ? "Service":"Role"))
                }
                let prefix = mode == .aqua ? "light" : "dark"
                for (name, text) in [("Waiting","正在检查解读与问答…"),
                                     ("Error",String(repeating:"服务返回的详细错误信息。",count:24)),
                                     ("Connected","解读与问答 · 测试模型 已连接")] {
                    NotificationCenter.default.post(name:Notification.Name("TestStatus"),object:text,userInfo:["busy":name=="Waiting"])
                    await pause(350)
                    precondition(window.contentView!.bounds.size == CGSize(width:780,height:610))
                    capture(prefix + name)
                }
            }
            print("PASS settings geometry and render, both appearances")
            @MainActor func inspect(_ action: String, _ body: @escaping @MainActor (NSButton, NSTextField?) -> Void) {
                let timer = Timer(timeInterval:0.35,repeats:false) { _ in
                    MainActor.assumeIsolated {
                        guard let modal = NSApp.modalWindow, let root = modal.contentView else { fatalError("Missing dialog") }
                        @MainActor func descendants(_ view:NSView) -> [NSView] {
                            [view] + view.subviews.flatMap { descendants($0) }
                        }
                        let views = descendants(root)
                        let buttons = views.compactMap { $0 as? NSButton }
                        guard let button = buttons.first(where: { $0.title == action }) else { fatalError("Missing button " + action) }
                        let field = views.compactMap { $0 as? NSTextField }.first { $0.isEditable }
                        if let field {
                            let gap = field.convert(field.bounds,to:nil).minY - button.convert(button.bounds,to:nil).maxY
                            print("DIALOG gap",field.placeholderString ?? "",action,gap)
                            precondition(gap > 0 && gap <= 24)
                        }
                        body(button,field)
                    }
                }
                RunLoop.main.add(timer,forMode:.modalPanel)
            }
            @MainActor func enter(_ text:String, in field:NSTextField?) {
                guard let field, let editor = field.currentEditor() as? NSTextView else { fatalError("Missing keyboard focus") }
                editor.insertText(text,replacementRange:NSRange(location:0,length:editor.string.utf16.count))
            }
            @MainActor func press(_ character:String, code:UInt16) {
                let modal = NSApp.modalWindow!
                let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:modal.windowNumber,
                    context:nil,characters:character,charactersIgnoringModifiers:character,isARepeat:false,keyCode:code)!
                print("DIALOG key",code)
                NSApp.postEvent(event,atStart:true)
                let timeout = Timer(timeInterval:2,repeats:false) { _ in
                    MainActor.assumeIsolated {
                        if NSApp.modalWindow === modal { fatalError("Dialog did not respond to keyboard") }
                    }
                }
                RunLoop.main.add(timeout,forMode:.modalPanel)
            }
            inspect("创建") { button, field in
                precondition(!button.isEnabled)
                enter("  Papers  ",in:field)
                precondition(button.isEnabled)
                press("\r",code:36)
            }
            reader.editShelf()
            let created = reader.organizer.groups.first { $0.name == "Papers" }!
            inspect("保存") { button, field in
                precondition(!button.isEnabled && field?.stringValue == "Papers")
                enter("Reading",in:field)
                button.performClick(nil)
            }
            reader.editShelf(created)
            precondition(reader.organizer.groups.first?.name == "Reading")
            inspect("创建") { button, field in
                let modal = NSApp.modalWindow!
                let compact = modal.frame
                let editor = field?.currentEditor()
                enter(" reading ",in:field)
                precondition(!button.isEnabled && modal.frame.height == compact.height + 20)
                precondition(field?.currentEditor() === editor)
                enter("Reading 2",in:field)
                precondition(button.isEnabled && modal.frame.height == compact.height)
                precondition(field?.currentEditor() === editor)
                enter("Reading",in:field)
                precondition(!button.isEnabled)
                press("\u{1b}",code:53)
            }
            reader.editShelf()
            precondition(reader.organizer.groups.count == 1)
            inspect("取消") { button, _ in button.performClick(nil) }
            reader.deleteShelf(reader.organizer.groups[0])
            precondition(reader.organizer.groups.count == 1)
            inspect("删除分组") { button, _ in
                precondition(button.hasDestructiveAction && button.keyEquivalent != "\r")
                button.performClick(nil)
            }
            reader.deleteShelf(reader.organizer.groups[0])
            precondition(reader.organizer.groups.isEmpty)
            print("PASS group create, duplicate, rename, cancel and deletion")
            inspect("保存") { button, field in
                precondition(!button.isEnabled && field?.stringValue == "原会话")
                let compact = NSApp.modalWindow!.frame.height
                enter("  研究方法  ",in:field)
                precondition(button.isEnabled && NSApp.modalWindow!.frame.height == compact)
                press("\r",code:36)
            }
            let title = AppDialog.input("重命名会话",placeholder:"会话标题",initial:"原会话")
            precondition(title == "研究方法")
            print("PASS conversation rename dialog and dynamic group validation spacing")
            inspect("删除") { button, _ in
                let root = NSApp.modalWindow!.contentView!
                let stack = root.subviews.compactMap { $0 as? NSStackView }.first!
                let header = stack.arrangedSubviews[0] as! NSStackView
                let column = header.arrangedSubviews[1] as! NSStackView
                precondition(header.arrangedSubviews.first is NSImageView && column.arrangedSubviews.count == 1)
                let title = column.arrangedSubviews[0] as! NSTextField
                let detail = stack.arrangedSubviews[1] as! NSTextField
                precondition(title.alignment == .left && detail.alignment == .left)
                precondition(title.stringValue == "删除这条批注吗？" && detail.stringValue.contains("⌘Z"))
                let cancel = root.subviews.compactMap { $0 as? NSButton }.first { $0.title == "取消" }!
                precondition(button.hasDestructiveAction && button.keyEquivalent.isEmpty)
                precondition(cancel.frame.width == button.frame.width && cancel.frame.maxX < button.frame.minX)
                press("\u{1b}",code:53)
            }
            precondition(!AppDialog.confirmAnnotationRemoval())
            let longTitle = "《" + String(repeating:"Language Models and Evaluation ",count:6) + "》"
            inspect("重新速读") { button, _ in
                let modal = NSApp.modalWindow!
                let stack = modal.contentView!.subviews.compactMap { $0 as? NSStackView }.first!
                let header = stack.arrangedSubviews[0] as! NSStackView
                let column = header.arrangedSubviews[1] as! NSStackView
                let labels = (column.arrangedSubviews + stack.arrangedSubviews).compactMap { $0 as? NSTextField }
                precondition(header.arrangedSubviews.first is NSImageView && labels.allSatisfy { $0.alignment == .left })
                precondition(labels.map(\.stringValue) == ["确定要重新速读吗？",longTitle,"可能产生费用。"])
                precondition(labels[1].bounds.height > labels[0].bounds.height)
                precondition(button.keyEquivalent.isEmpty && !button.hasDestructiveAction)
                press("\u{1b}",code:53)
            }
            precondition(!AppDialog.confirm("确定要重新速读吗？","可能产生费用。",subtitle:longTitle,action:"重新速读",destructive:false))
            inspect("好") { button, _ in
                precondition(NSApp.modalWindow!.contentView!.subviews.contains { $0 is NSScrollView })
                button.performClick(nil)
            }
            AppDialog.notify(String(repeating:"无法打开文件。\n",count:90))
            print("PASS multiline subject, escape and scrollable detail")
            let paper = try! Library.importPDF(URL(fileURLWithPath:CommandLine.arguments[1]))
            reader.papers = [paper]
            reader.select(paper.id)
            window.contentView = NSHostingView(rootView:LibrarySidebar().environmentObject(reader))
            window.setContentSize(NSSize(width:264,height:710))
            await pause(420)
            @MainActor func searchField(_ v:NSView) -> NSSearchField? {
                if let field = v as? NSSearchField {return field}
                for sub in v.subviews { if let field = searchField(sub) {return field} }
                return nil
            }
            capture("library")
            reader.organizer.groups = [Shelf(name:"优化算法"),Shelf(name:"阅读计划")]
            for mode in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named:mode)
                await pause(320)
                capture(mode == .aqua ? "lightLibrary" : "darkLibrary")
            }
            for id in ["all","stars","knowledge",reader.organizer.groups[0].id] {
                NotificationCenter.default.post(name:Notification.Name("TestDrop"),object:id)
                await pause(250)
                capture(id == "all" ? "dropAll" : id == "stars" ? "dropStar" : id == "knowledge" ? "dropKnowledge" : "dropGroup")
            }
            NotificationCenter.default.post(name:Notification.Name("TestDrop"),object:"")
            let originalPrefs = reader.prefs
            reader.prefs = Preferences()
            reader.prefs.parsing = .off
            NotificationCenter.default.post(name:Notification.Name("TestKnowledge"),object:paper.id)
            for _ in 0..<200 where reader.activeStudy(paper.id) != nil { await pause(50) }
            precondition(reader.matches(paper.id,"knowledge"))
            NotificationCenter.default.post(name:Notification.Name("TestKnowledge"),object:paper.id)
            precondition(reader.activeStudy(paper.id) == nil)
            reader.prefs = originalPrefs
            print("PASS sidebar knowledge drop without models")
            let field = searchField(window.contentView!)!
            precondition(window.makeFirstResponder(field))
            await pause(150)
            let editor = field.currentEditor() as! NSTextView
            editor.setMarkedText("lunwen",selectedRange:NSRange(location:6,length:0),replacementRange:NSRange(location:0,length:0))
            reader.showNotice("后台任务完成")
            await pause(160)
            precondition(editor.hasMarkedText() && reader.search.isEmpty && editor.string=="lunwen")
            editor.insertText("论文",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
            await pause(150)
            precondition(reader.search=="论文")
            print("PASS library IME composition, background refresh and commit")
            editor.insertText("no_match_9175",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
            await pause(220)
            precondition(reader.search == "no_match_9175" && reader.libraryResults.isEmpty)
            reader.changeScope("stars")
            await pause(200)
            precondition(field.stringValue.isEmpty && reader.current == paper.id)
            reader.changeScope("all")
            print("PASS library search field typing, empty results and scope reset")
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
            let popup = DownloadPopup()
            let menu = popup.makeMenu(reader)
            let checkMenu: @MainActor @Sendable () -> Void = {
                    let items = menu.items.filter { !$0.isSeparatorItem }
                    precondition(items.count == 6 && items.allSatisfy { $0.view == nil && $0.image?.isValid == true })
                    precondition(items.map(\.isEnabled) == [true,false,false,false,false,true])
                    menu.cancelTracking()
                    print("PASS native download popup while tracking, six images and enabled states")
            }
            let timer = Timer(timeInterval:0.25,repeats:false) { _ in
                MainActor.assumeIsolated { checkMenu() }
            }
            RunLoop.main.add(timer,forMode:.eventTracking)
            menu.popUp(positioning:nil,at:NSPoint(x:100,y:12),in:window.contentView!)
            precondition(!timer.isValid && popup.selection == nil)
            print("PASS 101 progress values with 11 toolbar recreations and cancellation")
            exit(0)
        }
        app.run()
    }
}
