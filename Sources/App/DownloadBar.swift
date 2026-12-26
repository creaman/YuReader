import SwiftUI

struct DownloadBar: View {
    @EnvironmentObject private var reader: Reader
    @StateObject private var popup = DownloadPopup()

    var body: some View {
        Button { popup.present(for:reader) } label: {
            Label("导出", systemImage:"arrow.down.to.line")
        }
        .background(DownloadAnchor(popup:popup).allowsHitTesting(false))
        .help("导出 PDF、解读、批注或论文引用")
    }
}

private struct DownloadAnchor: NSViewRepresentable {
    let popup: DownloadPopup
    func makeNSView(context:Context) -> NSView {
        let view = NSView()
        popup.anchor = view
        return view
    }
    func updateNSView(_ view:NSView,context:Context) { popup.anchor = view }
}

@MainActor final class DownloadPopup: NSObject, ObservableObject {
    weak var anchor: NSView?
    private(set) var selection: DownloadFormat?

    @objc private func choose(_ item:NSMenuItem) { selection = DownloadFormat(rawValue:item.tag) }

    func makeMenu(_ reader:Reader)->NSMenu {
        let menu = NSMenu(title:"导出")
        menu.autoenablesItems = false
        func item(_ format: DownloadFormat, _ title: String? = nil) -> NSMenuItem {
            let option = NSMenuItem(title:title ?? format.title,action:#selector(choose(_:)),keyEquivalent:"")
            option.target = self
            option.tag = format.rawValue
            option.isEnabled = DownloadRequest(format,reader:reader) != nil
            option.image = NSImage(systemSymbolName:format.symbol,accessibilityDescription:nil)
            return option
        }
        menu.addItem(item(.original))
        menu.addItem(item(.chinese))
        menu.addItem(.separator())
        for format in [DownloadFormat.quick,.deep] {
            let parent = item(format)
            parent.action = nil
            parent.image = NSImage(systemSymbolName:format == .quick ? "bolt" : "book",accessibilityDescription:nil)
            let sub = NSMenu(title:format.title)
            sub.autoenablesItems = false
            sub.addItem(item(format,"网页 · HTML"))
            sub.addItem(item(format == .quick ? .quickMD : .deepMD))
            parent.submenu = sub
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        menu.addItem(item(.annotations))
        menu.addItem(item(.bibtex))
        return menu
    }

    func present(for reader:Reader) {
        guard let anchor, anchor.window != nil, let paper = reader.current else { return }
        let menu=makeMenu(reader)
        selection = nil
        let y = anchor.isFlipped ? anchor.bounds.maxY + 6 : anchor.bounds.minY - 6
        menu.popUp(positioning:nil,at:NSPoint(x:anchor.bounds.minX,y:y),in:anchor)
        // Open the save panel only after native menu tracking has finished.
        guard reader.current == paper else { return }
        if let selection { reader.download(selection) }
    }
}
