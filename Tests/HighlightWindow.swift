import SwiftUI
import PDFKit

@main @MainActor struct HighlightWindow {
    static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            setbuf(stdout,nil)
            precondition(Library.root.path==ProcessInfo.processInfo.environment["TEST_LIBRARY"])
            let dir=URL(fileURLWithPath:CommandLine.arguments[1])
            let pairs=URL(fileURLWithPath:CommandLine.arguments[2])
            let doc=try! Library.importPDF(dir.appendingPathComponent("en/1609.04747.pdf"))
            let r=Reader()
            r.prefs.addService(.openAI)
            r.prefs.connections[0].sealedKey = Data([1])
            r.papers=[doc]
            try! FileManager.default.copyItem(at:pairs.appendingPathComponent("1609.04747/result.mono.pdf").resolvingSymlinksInPath(),to:doc.translation)
            let main=NSWindow(contentRect:NSRect(x:150,y:130,width:1160,height:640),styleMask:[.titled,.closable],backing:.buffered,defer:false)
            for (i,v) in [r.sourceView,r.second].enumerated() {
                main.contentView!.addSubview(v)
                v.frame=NSRect(x:i*580,y:0,width:580,height:640)
            }
            NSApp.activate(ignoringOtherApps:true)
            main.makeKeyAndOrderFront(nil)
            r.select(doc.id)
            r.switchPDF(.original)
            r.layoutPDFs()
            @MainActor func pause(_ n:Int)async {try? await Task.sleep(for:.milliseconds(n))}
            @MainActor func key(_ ch:String,_ code:UInt16,_ mods:NSEvent.ModifierFlags=[]) {
                let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:main.windowNumber,context:nil,characters:ch,charactersIgnoringModifiers:ch,isARepeat:false,keyCode:code)!
                NSApp.postEvent(e,atStart:true)
            }
            @MainActor func mouse(_ type:NSEvent.EventType,_ point:CGPoint) {
                let e=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:main.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                NSApp.postEvent(e,atStart:false)
            }
            for (side,v) in [r.sourceView,r.second].enumerated() {
                NSApp.appearance=NSAppearance(named:side==0 ? .aqua:.darkAqua)
                if side==1 {r.switchPDF(.comparison);r.layoutPDFs()}
                await pause(500)
                for _ in 0..<60 where !main.isKeyWindow {
                    NSApp.activate(ignoringOtherApps:true)
                    await pause(50)
                }
                print("KEYWINDOW",main.isKeyWindow)
                let page=v.document!.page(at:0)!
                let match=page.string!.range(of:side==0 ? "overview":"梯度下降",options:.caseInsensitive)!
                let selection=page.selection(for:NSRange(match,in:page.string!))!
                if !v.visibleRect.intersects(v.convert(selection.bounds(for:page),from:page)) {v.go(to:selection)}
                await pause(150)
                let rect=v.convert(v.convert(selection.bounds(for:page),from:page),to:nil)
                let start=CGPoint(x:rect.minX+1,y:rect.midY),end=CGPoint(x:rect.maxX-1,y:rect.midY)
                print("RECT",side,rect,v.bounds)
                for attempt in 0...1 {
                    await pause(100)
                    mouse(.leftMouseDown,start)
                    mouse(.leftMouseDragged,end)
                    let t=ProcessInfo.processInfo.systemUptime
                    mouse(.leftMouseUp,end)
                    for _ in 0..<100 where v.highlights.toolbar==nil {await pause(4)}
                    let elapsed=(ProcessInfo.processInfo.systemUptime-t)*1000
                    print("DRAG",side,attempt,elapsed,v.currentSelection?.string ?? "nil",v.highlights.toolbar != nil)
                    guard let bar=v.highlights.toolbar,elapsed<=200 else {exit(3)}
                    if attempt==0 {
                        key("\u{1b}",53)
                        await pause(100)
                        precondition(v.highlights.toolbar==nil)
                        v.clearSelection()
                        continue
                    }
                    if let path=ProcessInfo.processInfo.environment["HIGHLIGHT_CAPTURE"],let content=main.contentView,let bitmap=content.bitmapImageRepForCachingDisplay(in:content.bounds) {
                        content.cacheDisplay(in:content.bounds,to:bitmap)
                        try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path+"/side"+String(side)+".png"))
                    }
                    let copy=NSMenuItem(title:"复制",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
                    copy.target=v
                    main.makeFirstResponder(v)
                    precondition(v.responds(to:copy.action!) && v.currentSelection?.string==selection.string)
                    guard let ask=bar.subviews.compactMap({$0 as? NSButton}).first(where:{$0.toolTip=="询问 SideChat"}) else {exit(12)}
                    _=ask.sendAction(ask.action!,to:ask.target)
                    precondition(r.asking && r.chat.focus?.excerpt==selection.string)
                    r.asking=false
                    r.chat.focus=nil
                    print("ROUTE",side,"copy selector, SideChat excerpt")
                    v.highlights.presentSelection()
                    guard let current=v.highlights.toolbar else {exit(13)}
                    let button=current.subviews.compactMap{$0 as? NSButton}.first{$0.tag==side+1}!
                    let center=current.convert(CGPoint(x:button.frame.midX,y:button.frame.midY),to:nil)
                    mouse(.leftMouseDown,center)
                    let clicked=ProcessInfo.processInfo.systemUptime
                    mouse(.leftMouseUp,center)
                    for _ in 0..<100 where v.highlights.records.isEmpty {await pause(3)}
                    let elapsedClick=(ProcessInfo.processInfo.systemUptime-clicked)*1000
                    print("CLICK",side,elapsedClick,v.highlights.records.count)
                    guard elapsedClick<=100,v.highlights.records.first?.color.rawValue==side+1 else {exit(4)}
                    await pause(180)
                    let raster=NSImage(size:page.bounds(for:.mediaBox).size)
                    raster.lockFocus()
                    NSColor.white.setFill()
                    page.bounds(for:.mediaBox).fill()
                    page.draw(with:.mediaBox,to:NSGraphicsContext.current!.cgContext)
                    raster.unlockFocus()
                    let image=NSBitmapImageRep(data:raster.tiffRepresentation!)!
                    let box=v.highlights.records[0].lines[0].rect
                    let scale=CGFloat(image.pixelsWide)/page.bounds(for:.mediaBox).width
                    var chromatic=0
                    for x in Int(box.minX*scale)..<Int(box.maxX*scale) {
                        for y in Int(box.minY*scale)..<Int(box.maxY*scale) {
                            let c=image.colorAt(x:x,y:image.pixelsHigh-y-1)!.usingColorSpace(.sRGB)!
                            if (side==0 ? c.greenComponent:c.blueComponent)-c.redComponent>0.08 {chromatic+=1}
                        }
                    }
                    print("PIXELS",side,chromatic)
                    if let path=ProcessInfo.processInfo.environment["HIGHLIGHT_CAPTURE"] {
                        try! image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path+"/page"+String(side)+".png"))
                    }
                    precondition(chromatic>10)
                    let middle=CGPoint(x:rect.midX,y:rect.midY)
                    mouse(.leftMouseDown,middle);mouse(.leftMouseUp,middle)
                    await pause(180)
                    print("EDIT",side,v.highlights.toolbar != nil)
                    guard v.highlights.toolbar != nil else {exit(5)}
                    guard let edit=v.highlights.toolbar?.subviews.compactMap({$0 as? NSButton}).first(where:{$0.toolTip=="添加备注"}) else {exit(7)}
                    precondition(edit.image != nil)
                    let point=edit.convert(CGPoint(x:edit.bounds.midX,y:edit.bounds.midY),to:nil)
                    let openTime=ProcessInfo.processInfo.systemUptime
                    mouse(.leftMouseDown,point);mouse(.leftMouseUp,point)
                    for _ in 0..<50 where v.highlights.editor==nil {await pause(5)}
                    guard let editor=v.highlights.editor else {exit(8)}
                    for _ in 0..<30 where editor.input.window==nil {await pause(3)}
                    precondition(editor.input.window != nil)
                    let opened=(ProcessInfo.processInfo.systemUptime-openTime)*1000
                    print("OPEN",side,opened)
                    precondition(opened<=150)
                    await pause(300)
                    let input=editor.input
                    precondition(input.window != nil)
                    if let path=ProcessInfo.processInfo.environment["HIGHLIGHT_CAPTURE"],let content=input.window?.contentView,let bitmap=content.bitmapImageRepForCachingDisplay(in:content.bounds) {
                        content.cacheDisplay(in:content.bounds,to:bitmap)
                        try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path+"/editor"+String(side)+".png"))
                    }
                    input.setMarkedText("zhong",selectedRange:NSRange(location:5,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
                    await pause(260)
                    precondition(v.highlights.records[0].note==nil)
                    let before=r.mode
                    r.switchPDF(before == .original ? .comparison : .original)
                    precondition(r.mode==before && input.hasMarkedText() && v.highlights.editor === editor)
                    print("PASS preserve in-progress composition on mode switch",side)
                    input.insertText("中文备注\n",replacementRange:NSRange(location:0,length:5))
                    await pause(300)
                    precondition(v.highlights.records.first?.note=="中文备注\n")
                    input.breakUndoCoalescing()
                    await pause(50)
                    input.undoManager?.removeAllActions()
                    input.insertText("第二行",replacementRange:NSRange(location:NSNotFound,length:0))
                    input.breakUndoCoalescing()
                    let staged=AnnotationStore.draft(v.highlights.file!)
                    let saved=try! JSONDecoder().decode(AnnotationStore.Draft.self,from:Data(contentsOf:staged))
                    precondition(saved.text==input.string)
                    precondition(input.undoManager?.canUndo==true)
                    input.undoManager?.undo()
                    print("TEXTUNDO",input.string.debugDescription)
                    precondition(input.string=="中文备注\n")
                    input.undoManager?.redo()
                    precondition(input.string=="中文备注\n第二行")
                    editor.finish()
                    precondition(!FileManager.default.fileExists(atPath:staged.path))
                    await pause(350)
                    precondition(v.highlights.records.first?.note=="中文备注\n第二行")
                    main.makeKeyAndOrderFront(nil)
                    main.makeFirstResponder(v)
                    key("z",6,.command)
                    await pause(100)
                    precondition(v.highlights.records.first?.note==nil)
                    key("Z",6,[.command,.shift])
                    await pause(100)
                    precondition(v.highlights.records.first?.note=="中文备注\n第二行")
                    let right=NSEvent.mouseEvent(with:.rightMouseDown,location:middle,modifierFlags:[],timestamp:0,windowNumber:main.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                    precondition(v.menu(for:right)==nil)
                    final class Counter:@unchecked Sendable {var value=0}
                    let menus=Counter()
                    let watcher=NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:.main) { note in
                        menus.value+=1
                        (note.object as? NSMenu)?.cancelTracking()
                    }
                    precondition(main.contentView!.hitTest(middle)?.isDescendant(of:v)==true)
                    NSApp.sendEvent(right)
                    mouse(.rightMouseUp,middle)
                    await pause(80)
                    for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                        let click=NSEvent.mouseEvent(with:type,location:middle,modifierFlags:.control,timestamp:0,windowNumber:main.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                        NSApp.sendEvent(click)
                    }
                    await pause(80)
                    NotificationCenter.default.removeObserver(watcher)
                    precondition(menus.value==0)
                    print("PASS contextual clicks",side)
                    let prior=v.highlights.records[0]
                    var blank=prior
                    blank.note=nil
                    precondition(v.highlights.replace(blank.id,with:blank))
                    precondition(v.highlights.records[0].note==nil)
                    r.annotationHistory.step(redo:false)
                    precondition(v.highlights.records[0]==prior)
                    print("EDITOR",side,"IME autosave undo redo menu")
                    mouse(.leftMouseDown,middle);mouse(.leftMouseUp,middle)
                    await pause(150)
                    precondition(v.highlights.toolbar?.subviews.compactMap({$0 as? NSButton}).first(where:{$0.toolTip=="编辑备注"})?.image != nil)
                    guard let bubble=v.highlights.toolbar?.subviews.compactMap({$0 as? NSButton}).first(where:{$0.toolTip=="询问 SideChat"}) else {exit(13)}
                    r.chat.draft="解释这段"
                    _=bubble.sendAction(bubble.action!,to:bubble.target)
                    precondition(r.asking && r.chat.focus?.excerpt==prior.text && r.chat.draft=="解释这段")
                    r.returnToExcerpt(r.chat.focus!)
                    precondition(r.activePDF===v)
                    r.asking=false
                    print("BUBBLE",side,"draft and return")
                    await pause(350)
                    let pageForRemoval = v.document!.page(at:prior.lines[0].page)!
                    let rectForRemoval = v.convert(v.convert(prior.lines[0].rect,from:pageForRemoval),to:nil)
                    let pointForRemoval = CGPoint(x:rectForRemoval.midX,y:rectForRemoval.midY)
                    mouse(.leftMouseDown,pointForRemoval);mouse(.leftMouseUp,pointForRemoval)
                    await pause(150)
                    guard let remove = v.highlights.toolbar?.subviews.compactMap({$0 as? NSButton}).first(where:{$0.toolTip=="移除高亮"}) else {exit(14)}
                    let timer = Timer(timeInterval:0.3,repeats:false) { _ in
                        MainActor.assumeIsolated {
                            precondition(NSApp.modalWindow != nil)
                            let buttons = NSApp.modalWindow!.contentView!.subviews.compactMap { $0 as? NSButton }
                            let delete = buttons.first { $0.title == "删除" }!
                            precondition(delete.hasDestructiveAction && delete.keyEquivalent.isEmpty)
                            delete.performClick(nil)
                        }
                    }
                    RunLoop.main.add(timer,forMode:.modalPanel)
                    _ = remove.sendAction(remove.action!,to:remove.target)
                    timer.invalidate()
                    precondition(!v.highlights.records.contains { $0.id == prior.id })
                    r.annotationHistory.step(redo:false)
                    precondition(v.highlights.records.contains(prior))
                    print("PASS highlight confirmation and undo",side)
                    // Returning to the source can scroll or resize the PDF.
                    await pause(350)
                    let currentPage = v.document!.page(at:prior.lines[0].page)!
                    let target = v.convert(v.convert(prior.lines[0].rect,from:currentPage),to:nil)
                    let returnPoint = CGPoint(x:target.midX,y:target.midY)
                    precondition(v.visibleRect.contains(v.convert(returnPoint,from:nil)))
                    mouse(.leftMouseDown,returnPoint);mouse(.leftMouseUp,returnPoint)
                    await pause(150)
                    precondition(v.highlights.toolbar != nil)
                    key("H",4,[.command,.shift])
                    await pause(100)
                    guard v.highlights.toolbar==nil else {exit(6)}
                }
            }
            r.switchPDF(.original)
            await pause(350)
            let v=r.sourceView
            let sampleDoc=v.document!
            var sample=[TextHighlight]()
            for p in 0..<sampleDoc.pageCount {
                let page=sampleDoc.page(at:p)!
                let text=page.string ?? ""
                let matches=try! NSRegularExpression(pattern:"[A-Za-z]{3,15}").matches(in:text,range:NSRange(text.startIndex...,in:text))
                for m in matches.prefix(65) {
                    if let selection=page.selection(for:m.range),var entry=TextHighlight(selection,in:sampleDoc) {
                        entry.note="备注 "+String(sample.count)
                        sample.append(entry)
                    }
                }
                if sample.count>=499 {break}
            }
            let paper=r.paper!
            v.highlights.detach()
            try! Library.save(Array(sample.prefix(499)),to:paper.directory.appendingPathComponent("Highlights.json"))
            v.highlights.attach(paper,translated:false)
            precondition(r.annotationRows().count==500)
            let host=NSHostingView(rootView:AnnotationButton(history:r.annotationHistory).environmentObject(r))
            host.frame=NSRect(x:520,y:30,width:60,height:36)
            main.contentView!.addSubview(host)
            main.makeKeyAndOrderFront(nil)
            await pause(450)
            let center=host.convert(CGPoint(x:30,y:18),to:nil)
            let windows=Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
            let started=ProcessInfo.processInfo.systemUptime
            mouse(.leftMouseDown,center);mouse(.leftMouseUp,center)
            for _ in 0..<100 where !NSApp.windows.contains(where:{$0.isVisible && !windows.contains(ObjectIdentifier($0)) && $0.frame.width>300}) {await pause(5)}
            let elapsed=(ProcessInfo.processInfo.systemUptime-started)*1000
            print("LISTUI",elapsed)
            guard let pop=NSApp.windows.first(where:{$0.isVisible && !windows.contains(ObjectIdentifier($0)) && $0.frame.width>300}),elapsed<=250 else {exit(10)}
            await pause(250)
            if let path=ProcessInfo.processInfo.environment["HIGHLIGHT_CAPTURE"],let content=pop.contentView,let bitmap=content.bitmapImageRepForCachingDisplay(in:content.bounds) {
                content.cacheDisplay(in:content.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path+"/list.png"))
            }
            let frame = pop.frame, height = v.bounds.height, page = r.activePage
            @MainActor func checkList(_ count:Int) async {
                r.annotationHistory.objectWillChange.send()
                await pause(55)
                precondition(r.annotationRows().count == count && pop.isVisible && r.activePage == page)
                precondition(abs(v.bounds.height-height) <= 1 && abs(pop.frame.minY-frame.minY) <= 1 && abs(pop.frame.height-frame.height) <= 1)
            }
            for _ in 0..<20 {
                v.highlights.detach()
                r.second.highlights.detach()
                await checkList(0)
                r.second.highlights.attach(paper,translated:true)
                await checkList(1)
                v.highlights.attach(paper,translated:false)
                await checkList(500)
                v.highlights.detach()
                await checkList(1)
            }
            v.highlights.attach(paper,translated:false)
            r.annotationHistory.objectWillChange.send()
            await pause(200)
            print("PASS 20 annotation list cycles and stable reading position")
            let old=r.trail.past.count
            let point=CGPoint(x:pop.frame.width/2,y:pop.frame.height-126)
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:pop.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                NSApp.postEvent(event,atStart:false)
            }
            await pause(500)
            print("ROW",pop.isVisible,r.activePage,old,r.trail.past.count)
            precondition(!pop.isVisible && r.activePage==0)
            print("PASS list window",pop.frame.size)
            print("PASS native highlight drag, escape, toolbar click and reopen")
            exit(0)
        }
        app.run()
    }
}
