    static var settingsPage = ""
    func applicationDidFinishLaunching(_ notification:Notification) {
        Task { @MainActor in
            setbuf(stdout,nil)
            @MainActor func pause(_ ms:Int) async { try? await Task.sleep(for:.milliseconds(ms)) }
            NSApp.activate(ignoringOtherApps:true)
            await pause(900)
            let updater = UpdateChecker.shared
            var checks = 0
            let subscription = updater.$isChecking.sink { if $0 { checks += 1 } }
            defer { subscription.cancel() }
            @MainActor func select(_ title:String, page:String, count:Int) async {
                guard let menu = NSApp.mainMenu?.items.first?.submenu else {exit(1)}
                menu.update()
                let titles = menu.items.map { $0.isSeparatorItem ? "|" : $0.title }
                print("MENU",titles)
                guard let index = titles.firstIndex(of:title),
                      let settings = titles.firstIndex(of:"设置…"),
                      let about = titles.firstIndex(of:"关于柚读"),
                      titles.firstIndex(of:"检查更新…") == about + 1, about + 1 < settings,
                      menu.items[settings].keyEquivalent == ",",
                      menu.items[settings].keyEquivalentModifierMask == .command,
                      titles.filter({$0 == title}).count == 1, menu.items[index].isEnabled else {exit(2)}
                menu.performActionForItem(at:index)
                await pause(700)
                let windows = NSApp.windows.filter { $0.isVisible && $0.contentLayoutRect.size == CGSize(width:780,height:610) }
                print(title,Self.settingsPage,"windows",windows.count,"checks",checks)
                guard windows.count == 1, Self.settingsPage == page, checks == count else {exit(3)}
            }
            await select("设置…",page:"模型服务",count:0)
            precondition(Library.root.path == ProcessInfo.processInfo.environment["TEST_LIBRARY"])
            @MainActor func edit() async {
                NotificationCenter.default.post(name:Notification.Name("TestEdit"),object:nil)
                await pause(400)
            }
            @MainActor func closeChoosing(_ choice:NSApplication.ModalResponse) async {
                let win = NSApp.windows.first { $0.isVisible && $0.contentLayoutRect.size == CGSize(width:780,height:610) }!
                let timer = Timer(timeInterval:0.3,repeats:false) { _ in
                    MainActor.assumeIsolated {
                    guard NSApp.modalWindow != nil else {print("FAIL missing save prompt"); exit(6)}
                    let title = choice == .alertFirstButtonReturn ? "保存" : choice == .alertSecondButtonReturn ? "取消" : "不保存"
                    guard let button = NSApp.modalWindow?.contentView?.subviews.compactMap({$0 as? NSButton}).first(where:{$0.title == title}) else { fatalError("Missing " + title) }
                    button.performClick(nil)
                    NSApp.postEvent(NSEvent.otherEvent(with:.applicationDefined,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,subtype:0,data1:0,data2:0)!,atStart:true)
                    }
                }
                RunLoop.main.add(timer,forMode:.modalPanel)
                win.performClose(nil)
                timer.invalidate()
                print("CLOSE",choice.rawValue,win.isVisible)
                await pause(500)
                precondition(win.isVisible == (choice == .alertSecondButtonReturn))
            }
            await edit()
            let before = Library.load(Reader.prefsFile,fallback:Preferences())
            precondition(before.concurrency == 3 && before.connections.isEmpty)
            await closeChoosing(.alertSecondButtonReturn)
            await closeChoosing(.alertThirdButtonReturn)
            precondition(Library.load(Reader.prefsFile,fallback:Preferences()) == before)
            await select("设置…",page:"模型服务",count:0)
            await edit()
            await closeChoosing(.alertFirstButtonReturn)
            let saved = Library.load(Reader.prefsFile,fallback:Preferences())
            precondition(saved.connections.count == 1 && saved.connections.first?.provider == .openAI && saved.concurrency == 3)
            print("PASS isolated immediate settings, cancel, discard and save on window close")
            await select("设置…",page:"模型服务",count:0)
            await select("关于柚读",page:"关于",count:0)
            @MainActor func closeSettings() async {
                NSApp.windows.first { $0.isVisible && $0.contentView?.bounds.width == 780 }?.performClose(nil)
                await pause(450)
            }
            await closeSettings()
            await select("关于柚读",page:"关于",count:0)
            await closeSettings()
            await select("设置…",page:"模型服务",count:0)
            await select("检查更新…",page:"关于",count:1)
            for _ in 0..<200 where updater.isChecking { await pause(100) }
            print(updater.status)
            guard updater.release != nil else {exit(4)}
            await closeSettings()
            await select("检查更新…",page:"关于",count:2)
            for _ in 0..<200 where updater.isChecking { await pause(100) }
            guard updater.release != nil else {exit(5)}
            print("PASS menu order, settings, about and manual update")
            exit(0)
        }
    }
