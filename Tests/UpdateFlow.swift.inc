    func applicationDidFinishLaunching(_ notification:Notification) {
        Task { @MainActor in
            setbuf(stdout,nil)
            let updater=UpdateChecker.shared
            let output=URL(fileURLWithPath:ProcessInfo.processInfo.environment["PROBE_OUTPUT"]!)
            @MainActor func pause(_ ms:Int) async {try? await Task.sleep(for:.milliseconds(ms))}
            @MainActor func wait(_ test:()->Bool) async {
                for _ in 0..<1200 {
                    if test() {return}
                    await pause(100)
                }
                print("TIMEOUT",updater.status);exit(4)
            }
            @MainActor func window()->NSWindow? {
                NSApp.windows.first {$0.isVisible && $0.contentLayoutRect.size==CGSize(width:780,height:610)}
            }
            @MainActor func menu(_ title:String) async {
                let menu=NSApp.mainMenu!.items.first!.submenu!
                menu.update()
                menu.performActionForItem(at:menu.indexOfItem(withTitle:title))
                await wait { window() != nil }
                await pause(550)
            }
            @MainActor func snapshot(_ label:String){
                let view=window()!.contentView!
                let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                view.cacheDisplay(in:view.bounds,to:rep)
                try! rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(label+".png"))
                print(label,updater.status,updater.received)
            }
            @MainActor func press(_ label:String) async {
                await pause(250)
                guard let marker=UpdateMarker.views[label]?.value,let win=marker.window else {
                    print("FAIL missing",label,updater.status,UpdateMarker.views.keys);exit(5)
                }
                let p=marker.convert(NSPoint(x:marker.bounds.midX,y:marker.bounds.midY),to:nil)
                for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                    let event=NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
                    NSApp.postEvent(event,atStart:false)
                }
                print("CLICK",label,p)
                await pause(180)
            }
            NSApp.activate(ignoringOtherApps:true)
            await pause(850)
            await menu("关于柚读")
            snapshot("about")
            await press("check")
            await wait { !updater.isChecking && updater.release != nil }
            precondition(updater.newer)
            await pause(400)
            snapshot("available")
            await press("download")
            await wait {updater.received>=524288 || updater.phase == .failed}
            snapshot("downloading")
            await press("pause")
            await wait {updater.phase == .paused}
            snapshot("paused")
            let offset=updater.received
            precondition(offset>0)
            window()?.performClose(nil)
            await pause(400)
            await menu("检查更新…")
            await wait {!updater.isChecking}
            precondition(updater.received==offset)
            await press("resume")
            await wait {updater.received>offset || updater.phase == .failed}
            window()?.performClose(nil)
            await pause(500)
            await menu("关于柚读")
            await wait {updater.phase == .ready || updater.phase == .failed}
            await pause(450)
            snapshot("ready")
            precondition(updater.phase == .ready)
            let volume="/Volumes/YuReader"
            if !FileManager.default.fileExists(atPath:volume) {
                await press("open")
                await wait {FileManager.default.fileExists(atPath:volume+"/YuReader.app/Contents/Info.plist")}
                let image=updater.package!.file
                let images=Process(),pipe=Pipe()
                images.executableURL=URL(fileURLWithPath:"/usr/bin/hdiutil")
                images.arguments=["info","-plist"];images.standardOutput=pipe
                try! images.run()
                let info=try! PropertyListSerialization.propertyList(from:pipe.fileHandleForReading.readDataToEndOfFile(),format:nil) as! [String:Any]
                let found=(info["images"] as! [[String:Any]]).contains { entry in
                    guard let path=entry["image-path"] as? String, URL(fileURLWithPath:path).resolvingSymlinksInPath()==image.resolvingSymlinksInPath() else {return false}
                    return (entry["system-entities"] as? [[String:Any]])?.contains { ($0["mount-point"] as? String)==volume } == true
                }
                precondition(found)
                let dmg=Process();dmg.executableURL=URL(fileURLWithPath:"/usr/bin/hdiutil");dmg.arguments=["detach",volume]
                try! dmg.run();dmg.waitUntilExit();precondition(dmg.terminationStatus==0)
                print("PASS mounted verified image via button and detached test volume")
                NSApp.activate(ignoringOtherApps:true);await pause(500)
            }
            let handle=try! FileHandle(forWritingTo:updater.package!.file)
            try! handle.write(contentsOf:Data("invalid".utf8));try! handle.close()
            await press("open")
            await wait {updater.phase == .failed}
            snapshot("rejected")
            precondition(updater.received==0)
            print("PASS native menu, check, download, pause, reopen, resume, background, installation guide and tamper rejection")
            exit(0)
        }
    }
