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
            for p in r.papers {r.quickOpen(p);await pause(35)}
            precondition(r.papers.count==30)
            r.select(r.papers[0].id)
            try? await Task.sleep(for:.milliseconds(600))
            NSApp.activate(ignoringOtherApps:true)
            @MainActor func pause(_ n:Int)async {try? await Task.sleep(for:.milliseconds(n))}
            await pause(500)
            for _ in 0..<60 where NSApp.keyWindow==nil {
                NSApp.windows.first(where:{$0.isVisible && $0.canBecomeMain})?.makeKeyAndOrderFront(nil)
                await pause(50)
            }
            guard let main=NSApp.keyWindow else {print("FAIL main");exit(2)}
            @MainActor func key(_ ch:String,_ code:UInt16,_ cmd:Bool=false) {
                let w=main.attachedSheet ?? main
                let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:cmd ? .command:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,characters:ch,charactersIgnoringModifiers:ch,isARepeat:false,keyCode:code)!
                if cmd {print("MENU",ch,NSApp.mainMenu!.performKeyEquivalent(with:e))}
                else {w.sendEvent(e)}
            }
            r.changeScope("stars");r.search="zz";r.columns = .detailOnly
            await pause(350)
            let id=r.current
            @MainActor func field(_ v:NSView)->NSSearchField? {
                if let f=v as? NSSearchField,f.placeholderString?.contains("搜索全部")==true {return f}
                for sub in v.subviews {if let f=field(sub){return f}}
                return nil
            }
            for (i,style) in [NSAppearance.Name.aqua,.darkAqua,nil].enumerated() {
                NSApp.appearance=style.flatMap{NSAppearance(named:$0)}
                if i==1 {main.setContentSize(NSSize(width:990,height:610))}
                if i==2 && !main.styleMask.contains(.fullScreen) {main.toggleFullScreen(nil);await pause(1100)}
                let t=ProcessInfo.processInfo.systemUptime
                key("k",40,true)
                for _ in 0..<100 where field(main.contentView!)?.visibleRect.isEmpty != false || !(main.firstResponder is NSTextView) {await pause(5)}
                print("WINDOW",i,(ProcessInfo.processInfo.systemUptime-t)*1000,main.frame.size,main.styleMask.contains(.fullScreen))
                await pause(420)
                guard field(main.contentView!) != nil else {print("FAIL sheet");exit(2)}
                print("FOCUS",type(of:main.firstResponder!))
                guard let content=main.contentView,let search=field(content),
                      let editor=search.currentEditor() as? NSTextView else {exit(3)}
                @MainActor func measure(_ state:String)->CGRect {
                    let rect=search.convert(search.bounds,to:content)
                    print("LAYOUT",i,state,rect)
                    if let folder=ProcessInfo.processInfo.environment["SWITCH_CAPTURE"],
                       let bitmap=content.bitmapImageRepForCachingDisplay(in:content.bounds) {
                        content.cacheDisplay(in:content.bounds,to:bitmap)
                        try? bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder).appendingPathComponent("\(i)-\(state).png"))
                    }
                    return rect
                }
                let initial=measure("recent")
                let missing="__no_matching_paper_5837401__"
                key("\u{F701}",125)
                editor.insertText(missing,replacementRange:NSRange(location:0,length:editor.string.utf16.count))
                await pause(220)
                precondition(r.quickResults(missing).isEmpty && search.stringValue==missing)
                let empty=measure("empty")
                key("\r",36)
                await pause(100)
                precondition(r.switching && search.currentEditor() === editor)
                editor.insertText("",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
                await pause(220)
                let restored=measure("restored")
                precondition(initial==empty && initial==restored && search.stringValue.isEmpty)
                if i==0 {
                    for _ in 0..<20 {
                        for word in [missing,"1609.04747.pdf","a",""] {
                            editor.insertText(word,replacementRange:NSRange(location:0,length:editor.string.utf16.count))
                            await pause(60)
                            precondition(search.stringValue==word && search.currentEditor()===editor)
                            precondition(search.convert(search.bounds,to:content)==initial)
                        }
                    }
                    print("PASS 20 quick cycles")
                }
                print("PASS stable empty layout",i)
                if i==0 {
                    key("z",6);await pause(140);key("\u{1B}",53)
                } else {
                    key("\u{F701}",125);await pause(120)
                    if i==1 {key("\u{F700}",126);await pause(100);key("\u{F701}",125);await pause(100)}
                    key("\r",36)
                }
                await pause(450)
                print("RESULT",i,r.switching,field(main.contentView!)==nil,id==r.current,r.scope,r.search,r.browser.recent.count)
                precondition(!r.switching && (i != 0 || r.current==id))
                if i==1 {
                    r.columns = .all
                    await pause(600)
                    @MainActor func libraryField(_ view:NSView) -> NSSearchField? {
                        if let f=view as? NSSearchField, f.placeholderString=="搜索论文…" {return f}
                        for v in view.subviews {if let f=libraryField(v) {return f}}
                        return nil
                    }
                    guard let search=libraryField(content) else {fatalError("missing sidebar search")}
                    let point=search.convert(NSPoint(x:search.bounds.maxX+13,y:search.bounds.midY),to:nil)
                    for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                        NSApp.postEvent(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],
                            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:main.windowNumber,
                            context:nil,eventNumber:1,clickCount:1,pressure:1)!,atStart:false)
                    }
                    await pause(600)
                    precondition(r.scope=="all" && r.search.isEmpty && r.locateRequest>0)
                }
            }
            r.changeScope("recent")
            await pause(400)
            for p in r.papers {
                let t=ProcessInfo.processInfo.systemUptime
                key("k",40,true)
                for _ in 0..<100 where field(main.contentView!)?.currentEditor()==nil {await pause(5)}
                let ms=(ProcessInfo.processInfo.systemUptime-t)*1000
                guard let editor=field(main.contentView!)?.currentEditor() as? NSTextView,let meta=try? MetadataStore.load(p) else {print("FAIL input",r.switching,main.isKeyWindow,main.firstResponder as Any,field(main.contentView!) as Any,p.id);exit(2)}
                let term=meta.originalFilename
                editor.insertText(term,replacementRange:NSRange(location:NSNotFound,length:0))
                await pause(140)
                let matches=r.quickResults(term)
                guard let idx=matches.firstIndex(where:{$0.id==p.id}) else {print("FAIL search");exit(2)}
                for _ in 0..<idx {key("\u{F701}",125);await pause(65)}
                key("\r",36)
                await pause(220)
                print("KEYOPEN",p.id,ms,r.current==p.id && !r.switching)
                precondition(r.current==p.id && !r.switching && ms<=250)
            }
            print("PASS native quick switch, focus and locate")
            exit(0)
        }
    }
