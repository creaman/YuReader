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
            let package = updater.package!
            let fixture = ProcessInfo.processInfo.environment["TEST_UPDATE_DMG"]
            if let fixture {
                try! FileManager.default.createDirectory(at:package.directory,withIntermediateDirectories:true)
                try! FileManager.default.copyItem(at:URL(fileURLWithPath:fixture),to:package.file)
                await press("download")
                await wait { updater.phase == .ready || updater.phase == .failed }
                precondition(updater.phase == .ready)
                await pause(400)
                snapshot("ready")
            } else {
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
                print("PASS download, pause, reopen and resume")
            }
            @MainActor func choose(_ title:String) {
                let timer = Timer(timeInterval:0.6,repeats:false) { _ in
                    MainActor.assumeIsolated {
                        guard let view = NSApp.modalWindow?.contentView,
                              let button = view.subviews.compactMap({$0 as? NSButton}).first(where:{$0.title == title}) else {
                            print("FAIL confirmation",title);exit(6)
                        }
                        button.performClick(nil)
                    }
                }
                RunLoop.main.add(timer,forMode:.modalPanel)
            }
            reader!.transferring = true
            await press("open")
            precondition(updater.status.contains("后台任务"))
            reader!.transferring = false
            choose("取消")
            await press("open")
            await pause(800)
            precondition(updater.phase == .ready && package.saved == package.size)
            print("PASS busy guard and cancel")
            let original = try! Data(contentsOf:package.file)
            try! Data("invalid".utf8).write(to:package.file)
            choose("退出并安装")
            await press("open")
            await wait { updater.phase == .failed }
            snapshot("rejected")
            precondition(updater.received == 0)
            print("PASS tamper rejection")
            try! original.write(to:package.file)
            await press("resume")
            await wait { updater.phase == .ready }
            await pause(500)
            NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:.main) { _ in
                precondition(FileManager.default.fileExists(atPath:package.file.appendingPathExtension("json").path))
                let mounts = try! UpdateInstallation.volumes(for:package.file)
                precondition(mounts.count == 1)
                let mount = mounts[0].path
                let path = URL(fileURLWithPath:ProcessInfo.processInfo.environment["TEST_LIBRARY"]!).deletingLastPathComponent()
                try! Data(mount.utf8).write(to:path.appendingPathComponent("mount"))
                print("PASS installation initiated and application terminating")
            }
            choose("退出并安装")
            await press("open")
            await pause(30000)
            print("FAIL did not terminate",updater.status)
            exit(7)
        }
    }
