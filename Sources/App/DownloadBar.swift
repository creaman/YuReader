import SwiftUI

struct DownloadBar: View {
    @EnvironmentObject private var reader: Reader
    @StateObject private var popup = DownloadPopup()

    var body: some View {
        // Use the same toolbar Button style as translation and analysis.
        Button { popup.present(for:reader) } label: {
            Label("下载", systemImage:"arrow.down.to.line")
        }
        .background(DownloadAnchor(popup:popup).allowsHitTesting(false))
        .help("下载原文、中文译文、速读或精读")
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

@MainActor final class DownloadPopup: NSObject, ObservableObject, NSMenuDelegate {
    weak var anchor: NSView?
    private var selection: DownloadFormat?

    @objc private func choose(_ item:NSMenuItem) { selection = DownloadFormat(rawValue:item.tag) }

    func menu(_ menu:NSMenu, willHighlight item:NSMenuItem?) {
        for entry in menu.items { entry.view?.needsDisplay = true }
    }

    func makeMenu(_ reader:Reader)->NSMenu {
        let menu = NSMenu(title:"下载")
        menu.autoenablesItems = false
        menu.delegate = self
        for format in DownloadFormat.allCases {
            if format == .quick {menu.addItem(.separator())}
            let item = NSMenuItem(title:format.title,action:#selector(choose(_:)),keyEquivalent:"")
            item.target = self
            item.tag = format.rawValue
            item.isEnabled = DownloadRequest(format,reader:reader) != nil
            let row = DownloadRow(format)
            row.setAccessibilityEnabled(item.isEnabled)
            item.view = row
            menu.addItem(item)
        }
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
