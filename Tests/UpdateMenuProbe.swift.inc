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
                      titles.firstIndex(of:"检查更新…") == settings + 1,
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
