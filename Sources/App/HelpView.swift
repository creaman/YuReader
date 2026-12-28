import SwiftUI
import WebKit

struct HelpView: NSViewRepresentable {
    @MainActor private static weak var browser:WKWebView?

    @MainActor static var isActive:Bool {
        guard let window=browser?.window else {return false}
        return window.isKeyWindow
    }

    @MainActor static func focusSearch() {
        guard let view=browser,isActive else {return}
        view.window?.makeFirstResponder(view)
        view.evaluateJavaScript("focusHelpSearch()")
    }

    enum Topic:String { case start, privacy, licenses }
    @MainActor private static var topic = Topic.start

    @MainActor static func navigate(_ target:Topic) {
        topic = target
        if let view=browser, !view.isLoading { showTopic(in:view) }
    }

    @MainActor private static func showTopic(in view:WKWebView) {
        view.evaluateJavaScript("showTopic('\(topic.rawValue)')")
    }

    // Only the bundled help page can request these fixed local resources.
    final class Coordinator:NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private var keyMonitor: Any?
        deinit { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) } }

        func installKeyMonitor(for view: WKWebView) {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
                guard let view, let window = view.window, window.isKeyWindow,
                      event.window === window,
                      event.modifierFlags.intersection([.command,.option,.control,.shift]) == .command,
                      event.charactersIgnoringModifiers?.lowercased() == "f" else { return event }
                HelpView.focusSearch()
                return nil
            }
        }
        func userContentController(_ controller:WKUserContentController, didReceive message:WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let action = message.body as? String,
                  let url = message.webView?.url,
                  url.isFileURL, url.standardizedFileURL.path == Bundle.main.url(forResource:"help",withExtension:"html")?.standardizedFileURL.path else { return }
            if action == "LICENSE" || action == "ThirdParty" {
                if let file = Bundle.main.url(forResource:action,withExtension:"txt") { NSWorkspace.shared.open(file) }
            } else if let kind = EngineKind(rawValue:action) {
                if kind.executable != nil {
                    NSWorkspace.shared.open(kind.home.appendingPathComponent(kind.version+"/lib/python3.12/site-packages"))
                } else {
                    message.webView?.evaluateJavaScript("componentMissing()")
                }
            }
        }

        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
            HelpView.showTopic(in:webView)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context:Context) -> WKWebView {
        let configuration=WKWebViewConfiguration()
        configuration.userContentController.add(context.coordinator,name:"notice")
        configuration.websiteDataStore = .nonPersistent()
        let view=WKWebView(frame:.zero,configuration:configuration)
        Self.browser=view
        context.coordinator.installKeyMonitor(for: view)
        view.navigationDelegate=context.coordinator
        if let page=Bundle.main.url(forResource:"help",withExtension:"html") {
            view.loadFileURL(page,allowingReadAccessTo:page)
        }
        return view
    }

    func updateNSView(_ view:WKWebView,context:Context) {}
}

struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @ObservedObject private var updater = UpdateChecker.shared

    private func about() {
        updater.showAbout = true
        openSettings()
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于柚读") { about() }
            Button("检查更新…") {
                about()
                updater.check()
            }.disabled(updater.busy)
        }
        CommandGroup(replacing: .help) {
            Button("柚读使用帮助") { HelpView.navigate(.start); openWindow(id:"help") }
                .keyboardShortcut("/",modifiers:[.command,.shift])
            Button("隐私与数据安全") { HelpView.navigate(.privacy); openWindow(id:"help") }
            Button("开源许可与致谢") { HelpView.navigate(.licenses); openWindow(id:"help") }
        }
    }
}

private enum ProjectURL {
    static let home = URL(string:"https://yureader.xueqiusoft.com/")!
    static let repository = URL(string:"https://github.com/creaman/YuReader")!
    static let feedback = repository.appendingPathComponent("issues")
}

private struct ExternalLink: View {
    let title:String
    let destination:URL

    init(_ title:String, destination:URL) {
        self.title = title
        self.destination = destination
    }

    var body:some View {
        Link(destination:destination) {
            HStack(spacing:3) {
                Text(title)
                Image(systemName:"arrow.up.right").font(.caption.bold()).accessibilityHidden(true)
            }
        }
        .accessibilityLabel(title)
        .help("在浏览器中打开")
    }
}

struct AboutReader: View {
    let installationBlock: @MainActor () -> String?
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var updater = UpdateChecker.shared
    private let info = Bundle.main.infoDictionary ?? [:]
    private var version:String {
        let release = ["CFBundleShortVersionString", "YuReaderChannel"].compactMap { info[$0] as? String }.joined(separator:" ")
        return release + " (Build " + (info["CFBundleVersion"] as? String ?? "—") + ")"
    }

    @ViewBuilder private func updateAction(_ release:AppRelease,_ package:UpdatePackage)->some View {
        switch updater.phase {
        case .idle:
            Button("下载 \(release.version)",systemImage:"arrow.down.circle"){updater.download()}
                .buttonStyle(.borderedProminent)
        case .downloading,.stopping:
            Button("暂停",systemImage:"pause"){updater.pause()}.disabled(updater.phase == .stopping)
        case .paused,.failed:
            Button(updater.phase == .failed ? "重试" : updater.received==package.size ? "校验安装包":"继续下载",
                   systemImage:"arrow.clockwise"){updater.download()}
        case .verifying:
            ProgressView().controlSize(.small)
        case .ready:
            Button("在访达中显示",systemImage:"folder"){
                NSWorkspace.shared.activateFileViewerSelecting([package.file])
            }.buttonStyle(.borderless)
            Button("安装更新",systemImage:"shippingbox"){updater.install(blocked:installationBlock)}
                .buttonStyle(.borderedProminent)
        }
    }

    var body: some View {
        Section {
            HStack(spacing:12) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:58,height:58)
                VStack(alignment:.leading, spacing:4) {
                    Text("柚读 YuReader").font(.title3.bold())
                    Text(version).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                if updater.isChecking { ProgressView().controlSize(.small) }
                Button("检查更新") { updater.check() }.disabled(updater.busy)
            }
            VStack(alignment:.leading,spacing:9) {
                HStack(spacing:10) {
                    Text(updater.status).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    if updater.newer,let release=updater.release {
                        if let package=updater.package {
                            updateAction(release,package)
                        } else {
                            ExternalLink("查看发行页",destination:release.page)
                        }
                    }
                }
                if let package=updater.package {
                    if updater.phase == .ready {
                        Text("确认后将打开安装磁盘并退出柚读。将柚读拖入「应用程序」替换旧版，新版启动后会自动清理安装包。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    } else if updater.phase != .idle {
                        HStack(spacing:12) {
                            ProgressView(value:Double(updater.received),total:Double(package.size))
                                .progressViewStyle(.linear).accessibilityLabel("更新下载进度")
                            Text(String(format:"%.1f / %.1f MB  ·  %d%%",Double(updater.received)/1e6,Double(package.size)/1e6,updater.received*100/package.size))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                        }
                    }
                }
            }
        }
        Section("更新日志") {
            if let release = updater.release {
                DisclosureGroup("YuReader \(release.displayVersion)", isExpanded:$updater.expanded) {
                    ExternalLink("完整发行说明", destination:release.page)
                        .frame(maxWidth:.infinity, alignment:.leading)
                    Text(release.formattedNotes)
                        .font(.callout).textSelection(.enabled).fixedSize(horizontal:false, vertical:true)
                        .frame(maxWidth:.infinity, alignment:.leading).padding(.vertical,6)
                }
            }
            ExternalLink("历史版本与更新日志", destination:AppRelease.history)
        }
        Section {
            HStack(spacing:20) {
                Button("使用帮助") { HelpView.navigate(.start); openWindow(id:"help") }
                Button("隐私与数据安全") { HelpView.navigate(.privacy); openWindow(id:"help") }
                Button("开源许可与致谢") { HelpView.navigate(.licenses); openWindow(id:"help") }
            }.buttonStyle(.link)
            HStack(spacing:20) {
                ExternalLink("项目主页", destination:ProjectURL.home)
                ExternalLink("GitHub 源码", destination:ProjectURL.repository)
                ExternalLink("意见反馈", destination:ProjectURL.feedback)
            }
        } header: {
            Text("帮助与项目信息")
        } footer: {
            Text("© 2026 Hangzhou Xueyou Technology Co., Ltd.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private extension AppRelease {
    var formattedNotes: AttributedString {
        var result = AttributedString()
        for raw in (body ?? "").components(separatedBy:.newlines) {
            var line = raw.trimmingCharacters(in:.whitespaces)
            guard !line.isEmpty, line != "# YuReader \(version)" else { continue }
            let heading = line.hasPrefix("#")
            if heading { line = String(line.drop(while:{ $0 == "#" || $0 == " " })) }
            if line.hasPrefix("- ") || line.hasPrefix("* ") { line = "•  " + line.dropFirst(2) }
            if !result.characters.isEmpty { result += AttributedString(heading ? "\n\n" : "\n") }
            var text = (try? AttributedString(markdown:line, options:.init(interpretedSyntax:.inlineOnly))) ?? AttributedString(line)
            text.link = nil
            if heading { text.font = Font.headline }
            result += text
        }
        return result.characters.isEmpty ? AttributedString("此版本未提供更新说明。") : result
    }
}
