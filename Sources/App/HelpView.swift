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

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于柚读") { openWindow(id:"about") }
        }
        CommandGroup(replacing: .help) {
            Button("柚读使用帮助") { HelpView.navigate(.start); openWindow(id:"help") }
                .keyboardShortcut("/",modifiers:[.command,.shift])
            Button("隐私与数据安全") { HelpView.navigate(.privacy); openWindow(id:"help") }
            Button("开源许可与致谢") { HelpView.navigate(.licenses); openWindow(id:"help") }
            Divider()
            ProjectLinks()
        }
    }
}

private struct ProjectLinks: View {
    private let homepage = URL(string:"https://yureader.xueqiusoft.com/")!

    var body:some View {
        Group {
            Button("项目主页") { NSWorkspace.shared.open(homepage) }
            Button("意见反馈") { NSWorkspace.shared.open(URL(string:"https://github.com/creaman/YuReader/issues")!) }
        }
        .disabled(Bundle.main.object(forInfoDictionaryKey:"YuReaderChannel") != nil)
        .help(Bundle.main.object(forInfoDictionaryKey:"YuReaderChannel") == nil ? "在浏览器中打开" : "公开发行后可用")
    }
}

struct AboutReader: View {
    @Environment(\.openWindow) private var openWindow
    @StateObject private var updater = UpdateChecker()
    private let info = Bundle.main.infoDictionary ?? [:]
    private var version:String {
        let release = ["CFBundleShortVersionString", "YuReaderChannel"].compactMap { info[$0] as? String }.joined(separator:" ")
        return release + " (Build " + (info["CFBundleVersion"] as? String ?? "—") + ")"
    }

    var body:some View {
        VStack(spacing:10) {
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:88,height:88)
            Text("柚读  YuReader").font(.title.bold())
            Text(version).foregroundStyle(.secondary).textSelection(.enabled)
            Text("论文阅读、翻译与智能解读").padding(.vertical,6)
            Divider()
            HStack(spacing:22) { ProjectLinks() }
            HStack(spacing:22) {
                Button("隐私与数据安全") { HelpView.navigate(.privacy); openWindow(id:"help") }
                Button("开源许可与致谢") { HelpView.navigate(.licenses); openWindow(id:"help") }
            }
            HStack(spacing: 10) {
                Button("检查更新…") { updater.check() }
                    .disabled(updater.isChecking)
                if updater.isChecking { ProgressView().controlSize(.small) }
            }
            if let url = updater.releaseURL, let version = updater.latestVersion {
                HStack(spacing: 6) {
                    Text("发现 \(version)").foregroundStyle(.secondary)
                    Link("查看发行版", destination: url)
                }.font(.caption)
            } else if !updater.status.isEmpty {
                Text(updater.status).font(.caption).foregroundStyle(.secondary)
            }
            Text("© 2026 Hangzhou Xueyou Technology Co., Ltd.").font(.caption).foregroundStyle(.secondary).padding(.top,8)
        }
        .buttonStyle(.link).frame(width:310).padding(26)
    }
}
