    weak var testReader:Reader?
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            setbuf(stdout,nil)
            for _ in 0..<40 where testReader==nil { try? await Task.sleep(for:.milliseconds(120)) }
            guard let r=testReader else {print("FAIL reader"); exit(1)}
            let folder=URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_PAPERS"]!)
            let paths=(try! JSONSerialization.jsonObject(with:Data(contentsOf:folder.appendingPathComponent("manifest.json"))) as! [[String:Any]]).map{$0["file"] as! String}
            r.add(paths.map{folder.appendingPathComponent($0)},to:"all")
            await r.importTask?.value
            let doc=r.papers.first{(try? MetadataStore.load($0)?.originalFilename)=="1609.04747.pdf"}!
            let root=URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_TRANSLATIONS"]!)
            try! FileManager.default.copyItem(at:root.appendingPathComponent("1609.04747/result.mono.pdf"),to:doc.translation)
            r.clearSelection()
            r.select(doc.id)
            r.switchPDF(.original)
            NSApp.activate(ignoringOtherApps:true)
            @MainActor func pause(_ n:Int)async {try? await Task.sleep(for:.milliseconds(n))}
            await pause(600)
            guard let main=r.sourceView.window else {print("FAIL no PDF window");exit(2)}
            NSApp.activate(ignoringOtherApps:true)
            main.makeKeyAndOrderFront(nil)
            await pause(350)
            if main.styleMask.contains(.fullScreen) {main.toggleFullScreen(nil);await pause(1100)}
            main.setContentSize(NSSize(width:1280,height:780))
            await pause(500)
            @MainActor func browser(_ v:NSView)->WKWebView? {
                if let web=v as? WKWebView {return web}
                for child in v.subviews {if let web=browser(child){return web}}
                return nil
            }
            guard let appMenu = NSApp.mainMenu?.items.first?.submenu else { fatalError("missing application menu") }
            for item in NSApp.mainMenu!.items {
                guard let sub = item.submenu else { continue }
                sub.update()
                print("MENU",item.title,sub.items.map(\.title))
                precondition(sub.indexOfItem(withTitle:"后退") < 0)
                if sub === NSApp.windowsMenu {
                    precondition(!sub.items.contains { ["YuReader","柚读使用帮助"].contains($0.title) })
                }
            }
            appMenu.update()
            let aboutIndex = appMenu.indexOfItem(withTitle:"关于柚读")
            precondition(aboutIndex >= 0)
            appMenu.performActionForItem(at:aboutIndex)
            @MainActor func settingsWindow() -> NSWindow? {
                NSApp.windows.first { $0 !== main && $0.isVisible && $0.contentLayoutRect.size == CGSize(width:780,height:610) }
            }
            for _ in 0..<80 where settingsWindow() == nil || UpdateChecker.shared.showAbout {await pause(50)}
            guard let about=settingsWindow(), !UpdateChecker.shared.showAbout else {fatalError("missing Settings → About")}
            about.performClose(nil)
            main.makeKeyAndOrderFront(nil)
            await pause(350)
            print("PASS About in Settings")
            precondition(r.prefs.connections.isEmpty)
            for action in ["translate","quick","deep","chat"] {
                switch action {
                case "translate": r.translate()
                case "quick": r.analyze(.quick)
                case "deep": r.analyze(.deep)
                default: r.toggleChat()
                }
                for _ in 0..<60 where settingsWindow() == nil || r.modelSettingsPage != nil { await pause(50) }
                guard let config=settingsWindow(), r.modelSettingsPage == nil, main.attachedSheet == nil else { fatalError("missing settings "+action) }
                config.performClose(nil)
                main.makeKeyAndOrderFront(nil)
                await pause(300)
                print("PASS unconfigured "+action)
            }
            r.prefs.addService(.openAI)
            r.prefs.connections[0].sealedKey = Data([1])
            guard let menu=NSApp.mainMenu?.items.compactMap({$0.submenu}).first(where:{$0.indexOfItem(withTitle:"隐私与数据安全")>=0}) else {fatalError("missing help menu")}
            menu.update()
            menu.performActionForItem(at:menu.indexOfItem(withTitle:"柚读使用帮助"))
            @MainActor func helpWindow() -> NSWindow? {
                NSApp.windows.first { $0.title == "柚读使用帮助" && $0 !== main && $0.isVisible && $0.contentView.flatMap(browser) != nil }
            }
            for _ in 0..<120 where helpWindow() == nil { await pause(50) }
            guard let help=helpWindow(),let web=browser(help.contentView!) else {fatalError("missing help window")}
            for _ in 0..<80 where web.isLoading {await pause(50)}
            await pause(500)
            NSApp.activate(ignoringOtherApps:true)
            help.makeKeyAndOrderFront(nil)
            for _ in 0..<60 where !help.isKeyWindow {
                NSApp.activate(ignoringOtherApps:true)
                help.makeKeyAndOrderFront(nil)
                await pause(50)
            }
            print("FOCUS",help.isKeyWindow,HelpView.isActive,NSApp.isActive,NSApp.keyWindow?.title ?? "nil")
            precondition(help.isKeyWindow && HelpView.isActive)
            let before=r.place
            let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:help.windowNumber,context:nil,characters:"f",charactersIgnoringModifiers:"f",isARepeat:false,keyCode:3)!
            NSApp.sendEvent(event)
            await pause(300)
            let ready=try? await web.evaluateJavaScript("document.activeElement===field && document.links.length>=10 && location.protocol==='file:'") as? Bool
            print("HELP",ready as Any,r.find.visible,r.place==before,help.isKeyWindow)
            precondition(ready==true && !r.find.visible && !r.discovering && r.place==before)
            print("PASS help menu, native WebKit, focus and reading isolation")
            for (title,id) in [("隐私与数据安全","privacy"),("开源许可与致谢","licenses")] {
                _ = try? await web.evaluateJavaScript("field.value='xyzmissing';filter()")
                guard let menu=NSApp.mainMenu?.items.compactMap({$0.submenu}).first(where:{$0.indexOfItem(withTitle:"隐私与数据安全")>=0}) else {fatalError("missing active help menu")}
                menu.update()
                let index = menu.indexOfItem(withTitle:title)
                precondition(index >= 0)
                menu.performActionForItem(at:index)
                await pause(450)
                let hit = try? await web.evaluateJavaScript("!field.value && !document.getElementById('\(id)').hidden && Math.abs(document.getElementById('\(id)').getBoundingClientRect().top)<50") as? Bool
                precondition(hit == true)
            }
            let actions=try? await web.evaluateJavaScript("Array.from(document.querySelectorAll('[data-notice]'),b=>b.dataset.notice).join(',')") as? String
            precondition(actions=="LICENSE,ThirdParty,Translate,MinerU")
            _ = try? await web.evaluateJavaScript("document.querySelector('[data-notice=MinerU]').click()")
            await pause(350)
            let missing=try? await web.evaluateJavaScript("document.getElementById('noticeStatus').textContent.includes('尚未安装')") as? Bool
            precondition(missing==true)
            print("PASS privacy and license menu navigation")
            help.performClose(nil)
            main.makeKeyAndOrderFront(nil)
            await pause(400)
            @MainActor func key(_ ch:String,_ code:UInt16,_ mods:NSEvent.ModifierFlags=[]) {
                let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:main.windowNumber,context:nil,characters:ch,charactersIgnoringModifiers:ch,isARepeat:false,keyCode:code)!
                NSApp.postEvent(e,atStart:true)
            }
            @MainActor func fitButton(_ view:NSView)->FitControl? {
                if let b=view as? FitControl {return b}
                for sub in view.subviews {if let b=fitButton(sub){return b}}
                return nil
            }
            let fit=fitButton(main.contentView!)!
            precondition(fit.title=="适合宽度" && fit.toolTip?.contains("长按或右键")==true)
            @MainActor func clickFit(_ type:NSEvent.EventType,_ outside:Bool=false) {
                let control=fitButton(main.contentView!)!
                let point=control.convert(CGPoint(x:outside ? -12:control.bounds.midX,y:control.bounds.midY),to:nil)
                let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:main.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                NSApp.sendEvent(event)
            }
            final class MenuCheck:@unchecked Sendable {
                var titles=[String]()
                var checked=[String]()
                var menus=0
                var choose=""
                var active:NSMenu?
            }
            let check=MenuCheck()
            let watch=NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:.main){ notice in
                guard let m=notice.object as? NSMenu,m.title=="缩放与布局" else {return}
                check.menus+=1
                check.titles=m.items.map{$0.title}
                check.checked=m.items.filter{$0.state == .on}.map{$0.title}
                print("FIT MENU",check.menus,check.checked)
                check.active=m
                let timer=Timer(timeInterval:0.08,repeats:false) { _ in
                    MainActor.assumeIsolated {check.active?.cancelTracking()}
                }
                RunLoop.main.add(timer,forMode:.eventTracking)
                RunLoop.main.add(timer,forMode:.default)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.12) {
                    if !check.choose.isEmpty,let item=m.item(withTitle:check.choose) {
                        precondition(NSApp.sendAction(item.action!,to:item.target,from:item))
                    }
                    check.active=nil
                }
            }
            @MainActor func activateReader() async {
                for _ in 0..<50 where !main.isKeyWindow || !NSApp.isActive {
                    NSApp.activate(ignoringOtherApps:true)
                    main.makeKeyAndOrderFront(nil)
                    await pause(70)
                }
                precondition(main.isKeyWindow && NSApp.isActive)
            }
            await activateReader()
            r.setZoom(1.3)
            clickFit(.leftMouseDown);await pause(60);clickFit(.leftMouseUp)
            await pause(450)
            print("FIT CLICK",r.zoom,fit.bounds)
            precondition(abs(r.zoom-1)<0.001 && check.menus==0)
            r.setZoom(1.3)
            clickFit(.leftMouseDown);clickFit(.leftMouseDragged,true);clickFit(.leftMouseUp,true)
            await pause(460)
            precondition(check.menus==0 && abs(r.zoom-1.3)<0.001)
            await activateReader()
            clickFit(.leftMouseDown);await pause(180)
            precondition(check.menus==0)
            for _ in 0..<35 where check.menus == 0 {await pause(30)}
            clickFit(.leftMouseUp)
            precondition(check.menus==1 && abs(r.zoom-1.3)<0.001 && check.checked==["适合宽度","单页"])
            check.choose="双页"
            await activateReader()
            clickFit(.rightMouseDown);clickFit(.rightMouseUp)
            await pause(350)
            print("FIT DOUBLE",r.spread,r.fitPage,fit.title,fit.window != nil)
            precondition(r.spread && r.fitPage && fit.title=="适合双页")
            check.choose="适合宽度"
            await activateReader()
            clickFit(.rightMouseDown);clickFit(.rightMouseUp)
            await pause(350)
            precondition(!r.fitPage && check.checked==["适合双页","双页"])
            precondition(fit.title=="适合宽度")
            r.nudgeZoom(1.2)
            await activateReader()
            main.contentView?.layoutSubtreeIfNeeded()
            clickFit(.leftMouseDown);await pause(50);clickFit(.leftMouseUp)
            await pause(120)
            precondition(!r.fitPage && abs(r.zoom-1)<0.001)
            r.nudgeZoom(1.2)
            key("0",29,.command)
            await pause(300)
            precondition(!r.fitPage && abs(r.zoom-1)<0.001)
            r.changeLayout(false)
            await pause(350)
            check.choose="适合页面"
            await activateReader()
            clickFit(.rightMouseDown);clickFit(.rightMouseUp)
            await pause(300)
            precondition(r.fitPage && fit.title=="适合页面")
            r.nudgeZoom(1.2)
            await pause(180)
            precondition(!r.fitPage && fit.title=="适合页面")
            await activateReader()
            main.contentView?.layoutSubtreeIfNeeded()
            clickFit(.leftMouseDown);await pause(50);clickFit(.leftMouseUp)
            await pause(120)
            precondition(r.fitPage)
            r.nudgeZoom(1.2)
            r.clearSelection()
            r.select(doc.id)
            await pause(400)
            guard let reopened=fitButton(main.contentView!) else {exit(23)}
            precondition(reopened.title=="适合页面" && !r.fitPage)
            key("0",29,.command)
            await pause(300)
            precondition(r.fitPage)
            r.changeLayout(true)
            await pause(350)
            precondition(reopened.title=="适合双页")
            print("PASS remembered fit, manual zoom, click, shortcut, reopen")
            r.switchPDF(.comparison)
            await pause(350)
            check.choose=""
            await activateReader()
            clickFit(.rightMouseDown);clickFit(.rightMouseUp)
            await pause(150)
            precondition(check.titles==["适合宽度","适合页面"] && check.menus==5 && reopened.title=="适合页面")
            NotificationCenter.default.removeObserver(watch)
            r.switchPDF(.original)
            r.changeLayout(false)
            await pause(300)
            print("PASS fit click, drag, hold, cancel, menu, shortcut, comparison")
            @MainActor func field(_ v:NSView)->NSSearchField? {
                if let f=v as? NSSearchField,f.placeholderString?.hasPrefix("搜索")==true,f.placeholderString != "搜索论文…" {return f}
                for sub in v.subviews {if let f=field(sub){return f}}
                return nil
            }
            for sub in NSApp.mainMenu!.items {
                for item in sub.submenu?.items ?? [] where item.keyEquivalent.lowercased()=="g" {print("KEY",item.title,item.keyEquivalent,item.keyEquivalentModifierMask.rawValue)}
            }
            r.switchPDF(.comparison)
            await pause(300)
            for sync in [true,false] {
                if r.synced != sync {r.toggleSync()}
                for right in [true,false] {
                    r.goActive(6,in:r.sourceView)
                    if !sync {r.goActive(4,in:r.second)}
                    await pause(110)
                    let start=r.place!
                    let ref=SourceLink(document:doc.id,title:doc.title,page:2,excerpt:"gradient descent",kind:"选区")
                    r.visit(ref,translated:right)
                    await pause(150)
                    print("CITE",sync,right,r.mode,r.page,r.activePage,r.otherPosition as Any)
                    precondition(r.dual && r.rightActive==right && r.activePage==2)
                    if !sync {precondition(right ? r.page==start.page:r.otherPosition?.page==start.other?.page)}
                    r.navigate(forward:false)
                    await pause(150)
                    precondition(r.dual && r.synced==sync && r.page==start.page && r.rightActive==start.rightActive)
                    if !sync {precondition(r.otherPosition?.page==start.other?.page)}
                }
            }
            print("PASS dual citations and back")
            if !r.synced {r.toggleSync()}
            r.switchPDF(.original)
            r.go(6)
            await pause(420)
            let chapters=Chapter.list(r.sourceView.document?.outlineRoot)
            guard let idx=Chapter.current(in:chapters,page:6,top:nil) else {exit(7)}
            precondition(chapters[idx].index<=6 && Chapter.list(nil).isEmpty)
            print("PASS chapter index",idx,chapters.count)
            for (i,style) in [NSAppearance.Name.aqua,.darkAqua,nil].enumerated() {
                NSApp.appearance=style.flatMap{NSAppearance(named:$0)}
                if i==1 {main.setContentSize(NSSize(width:990,height:610));r.switchPDF(.comparison);r.toggleSync();r.activate(r.second)}
                if i==2 {r.columns = .detailOnly;r.toggleChat();if !main.styleMask.contains(.fullScreen){main.toggleFullScreen(nil);await pause(1000)}}
                await pause(400)
                await activateReader()
                precondition(!HelpView.isActive)
                let t=ProcessInfo.processInfo.systemUptime
                key("f",3,.command)
                for _ in 0..<200 where !r.find.visible || field(main.contentView!)?.currentEditor()==nil {await pause(5)}
                let elapsed=(ProcessInfo.processInfo.systemUptime-t)*1000
                print("FINDUI",i,elapsed,r.find.visible,r.find.scope,main.frame.size,main.styleMask.contains(.fullScreen))
                precondition(elapsed<=250 && r.find.visible && r.find.scope==(i==0 ? .original:.chinese))
                guard let editor=field(main.contentView!)?.currentEditor() as? NSTextView else {print("FAIL focus");exit(2)}
                if i==0 {
                    await pause(180)
                    let baseline=r.activePDF.bounds.height, page=r.activePage
                    let words=["yu_no_such_hit_542","1609.04747v2","gradient",""]
                    var delta:CGFloat=0
                    for _ in 0..<20 {
                        for word in words {
                            editor.insertText(word,replacementRange:NSRange(location:0,length:editor.string.utf16.count))
                            await pause(50)
                            for _ in 0..<150 where r.find.running {await pause(10)}
                            await pause(45)
                            precondition(!r.find.running && r.find.query==word && r.find.results.isEmpty==(word.isEmpty || word.hasPrefix("yu_no")))
                            delta=max(delta,abs(r.activePDF.bounds.height-baseline))
                            precondition(r.activePage==page && editor===field(main.contentView!)?.currentEditor())
                        }
                    }
                    print("FIND CYCLES",20,delta)
                    precondition(delta<=1)
                }
                await activateReader()
                precondition(main.firstResponder === editor)
                editor.setMarkedText("zhong",selectedRange:NSRange(location:5,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
                await pause(60)
                print("IME",editor.hasMarkedText(),r.find.query);precondition(editor.hasMarkedText() && r.find.query != "zhong")
                editor.insertText(i==0 ? "gradient":"的",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
                for _ in 0..<200 where r.find.running || r.find.results.isEmpty {await pause(10)}
                await activateReader()
                print("QUERY",r.find.query,r.find.results.count,main.firstResponder === editor,editor.hasMarkedText())
                precondition(main.firstResponder === editor && !editor.hasMarkedText() && !r.find.results.isEmpty)
                key("\r",36)
                for _ in 0..<100 where r.find.selected==nil {await pause(5)}
                print("NEXT",r.find.selected as Any);precondition(r.find.selected==0)
                key("g",5,.command);await pause(100)
                print("CMDG",r.find.selected as Any);precondition(r.find.selected==1)
                key("\r",36,.shift);await pause(100)
                print("PREV",r.find.selected as Any);precondition(r.find.selected==0)
                key("G",5,[.command,.shift]);await pause(90);print("CMDPREV",r.find.selected as Any);precondition(r.find.selected==r.find.results.count-1)
                if let path=ProcessInfo.processInfo.environment["FIND_CAPTURE"],let v=main.contentView,let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds) {
                    v.cacheDisplay(in:v.bounds,to:rep)
                    try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:path+"/window"+String(i)+".png"))
                }
                key("\u{1B}",53);await pause(100)
                print("ESC",r.find.visible,r.asking)
                precondition(!r.find.visible && r.asking==(i==2))
                r.find.query=""
            }
            await activateReader()
            guard let fileMenu=NSApp.mainMenu?.items.compactMap({$0.submenu}).first(where:{$0.indexOfItem(withTitle:"发现论文")>=0}),
                  let discovery=fileMenu.item(withTitle:"发现论文") else {fatalError("missing discovery")}
            fileMenu.update()
            precondition(discovery.isEnabled && discovery.keyEquivalent.isEmpty)
            fileMenu.performActionForItem(at:fileMenu.index(of:discovery))
            for _ in 0..<50 where !r.discovering {await pause(20)}
            precondition(r.discovering && !r.find.visible)
            r.returnToLibrary()
            await pause(400)
            precondition(!r.discovering && r.current == doc.id)
            print("PASS help and PDF shortcuts, discovery menu and return")
            if main.styleMask.contains(.fullScreen) { main.toggleFullScreen(nil);await pause(1600) }
            main.performClose(nil)
            await pause(500)
            precondition(!main.isVisible)
            guard let currentFile=NSApp.mainMenu?.items.compactMap({$0.submenu}).first(where:{$0.indexOfItem(withTitle:"发现论文")>=0}) else {fatalError("no file menu")}
            currentFile.update()
            currentFile.performActionForItem(at:currentFile.indexOfItem(withTitle:"发现论文"))
            for _ in 0..<60 where r.sourceView.window?.isVisible != true {await pause(50)}
            precondition(r.discovering && r.sourceView.window?.isVisible == true)
            print("PASS reopen reader via File after closing main window")
            print("PASS complete native reading workflow")
            exit(0)
        }
    }
