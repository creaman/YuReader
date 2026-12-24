import SwiftUI

struct FitButton: NSViewRepresentable {
    @ObservedObject var reader: Reader

    func makeNSView(context: Context) -> FitControl {
        let button = FitControl()
        button.bezelStyle = .accessoryBarAction
        button.showsBorderOnlyWhileMouseInside = true
        button.target = button
        button.action = #selector(FitControl.fit)
        button.keyEquivalent = "0"
        button.keyEquivalentModifierMask = .command
        return button
    }

    func updateNSView(_ button: FitControl, context: Context) {
        button.reader = reader
        button.title = reader.fitsWholePage ? (reader.spread ? "适合双页" : "适合页面") : "适合宽度"
        button.toolTip = button.title + " ⌘0\n长按或右键选择缩放与布局"
        button.setAccessibilityHelp(button.toolTip)
        button.isEnabled = context.environment.isEnabled
    }
}

final class FitControl: NSButton {
    weak var reader: Reader?
    private var hold: Task<Void, Never>?

    @objc func fit() { reader?.fitLayout() }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if event.modifierFlags.contains(.control) { showOptions(); return }
        cancelPress()
        highlight(true)
        hold = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            self?.showOptions()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if !bounds.contains(convert(event.locationInWindow, from: nil)) { cancelPress() }
    }

    override func mouseUp(with event: NSEvent) {
        let click = hold != nil && bounds.contains(convert(event.locationInWindow, from: nil))
        cancelPress()
        if click && isEnabled { fit() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        cancelPress()
        super.viewWillMove(toWindow: newWindow)
    }

    private func cancelPress() {
        hold?.cancel()
        hold = nil
        highlight(false)
    }

    override func rightMouseDown(with event: NSEvent) { showOptions() }

    override func accessibilityPerformShowMenu() -> Bool {
        showOptions()
        return isEnabled
    }

    private func showOptions() {
        // Consume the press before AppKit starts its nested menu tracking loop.
        cancelPress()
        guard isEnabled, let reader, let window else { return }
        if !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        let menu = NSMenu(title: "缩放与布局")
        func add(_ title: String, _ checked: Bool, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
        }
        add("适合宽度", !reader.fitsWholePage, #selector(widthFit))
        add(reader.spread ? "适合双页" : "适合页面", reader.fitsWholePage, #selector(pageFit))
        if !reader.dual {
            menu.addItem(.separator())
            add("单页", !reader.twoPages, #selector(single))
            add("双页", reader.twoPages, #selector(doublePage))
        }
        let y = isFlipped ? bounds.maxY + 4 : bounds.minY - 4
        menu.popUp(positioning: nil, at: NSPoint(x: bounds.minX, y: y), in: self)
    }

    @objc private func widthFit() { reader?.chooseFit(wholePage: false) }
    @objc private func pageFit() { reader?.chooseFit(wholePage: true) }
    @objc private func single() { reader?.changeLayout(false) }
    @objc private func doublePage() { reader?.changeLayout(true) }
}
