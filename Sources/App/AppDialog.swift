import AppKit

@MainActor enum AppDialog {
    static func make(_ title: String = "", _ detail: String = "") -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSApp.applicationIconImage
        alert.messageText = title
        alert.informativeText = detail
        return alert
    }

    static func notify(_ detail: String, title: String = "") {
        let alert = make(title, detail)
        alert.addButton(withTitle:"好")
        alert.runModal()
    }

    // Return must never trigger a destructive or billable operation.
    static func confirm(_ title: String, _ detail: String, action: String,
                        destructive: Bool = true, accessory: NSView? = nil) -> Bool {
        let alert = make(title, detail)
        alert.accessoryView = accessory
        alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"
        let button = alert.addButton(withTitle:action)
        button.hasDestructiveAction = destructive
        button.keyEquivalent = ""
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func input(_ title: String, detail: String = "", placeholder: String,
                      initial: String = "", action: String = "保存",
                      validate: @escaping (String) -> String? = { _ in nil }) -> String? {
        let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:420,height:158),
                            styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
        panel.title = title
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        let editor = NameEditor(initial:initial,placeholder:placeholder,action:action,validate:validate)
        panel.contentView = editor
        editor.configure(title,detail)
        panel.initialFirstResponder = editor.field
        panel.center()
        if let parent = NSApp.keyWindow {
            panel.setFrameOrigin(NSPoint(x:parent.frame.midX-panel.frame.width/2,y:parent.frame.midY-panel.frame.height/2))
        }
        defer { panel.orderOut(nil) }
        guard NSApp.runModal(for:panel) == .OK, editor.save.isEnabled else { return nil }
        return editor.value
    }

    private final class NameEditor: NSView, NSTextFieldDelegate {
        private var compactHeight:CGFloat = 158
        let field = NSTextField()
        private let hint = NSTextField(labelWithString:"")
        let save: NSButton
        private let cancel: NSButton
        private let initial: String
        private let validate: (String) -> String?
        var value: String { field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines) }

        init(initial: String, placeholder: String, action: String,
             validate: @escaping (String) -> String?) {
            self.initial = initial
            save = NSButton(title:action,target:nil,action:nil)
            cancel = NSButton(title:"取消",target:nil,action:nil)
            self.validate = validate
            super.init(frame:NSRect(x:0,y:0,width:420,height:158))
            field.frame = NSRect(x:94,y:64,width:304,height:26)
            field.bezelStyle = .roundedBezel
            field.placeholderString = placeholder
            field.setAccessibilityLabel(placeholder)
            field.stringValue = initial
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
            field.delegate = self
            hint.frame = NSRect(x:94,y:64,width:304,height:16)
            hint.font = .preferredFont(forTextStyle:.caption1)
            hint.textColor = .systemRed
            addSubview(field)
            hint.isHidden = true
            addSubview(hint)
            update()
        }

        func configure(_ title:String,_ detail:String) {
            compactHeight = detail.isEmpty ? 148 : 176
            window?.setContentSize(NSSize(width:420,height:compactHeight))
            let icon = NSImageView(image:NSApp.applicationIconImage)
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.frame = NSRect(x:22,y:compactHeight-78,width:56,height:56)
            let heading = NSTextField(labelWithString:title)
            heading.font = .preferredFont(forTextStyle:.headline)
            heading.frame = NSRect(x:94,y:compactHeight-42,width:304,height:20)
            let caption = NSTextField(labelWithString:detail)
            caption.textColor = .secondaryLabelColor
            caption.frame = NSRect(x:94,y:compactHeight-67,width:304,height:20)
            for view in [icon,heading,caption,field] as [NSView] { view.autoresizingMask = .minYMargin }
            for view in [icon,heading,caption,save,cancel] as [NSView] { addSubview(view) }
            for (i,button) in [save,cancel].enumerated() {
                button.frame = NSRect(x:320-i*88,y:18,width:82,height:32)
                button.target = self
                button.action = #selector(finish(_:))
            }
            save.keyEquivalent = "\r"
            cancel.keyEquivalent = "\u{1b}"
        }

        @objc private func finish(_ sender:NSButton) {
            NSApp.stopModal(withCode:sender === save ? .OK : .cancel)
        }

        required init?(coder: NSCoder) { nil }
        func controlTextDidChange(_ notification: Notification) { update() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                if save.isEnabled { save.performClick(nil) }
            case #selector(NSResponder.cancelOperation(_:)):
                cancel.performClick(nil)
            default: return false
            }
            return true
        }

        private func update() {
            let message = value.isEmpty ? nil : validate(value)
            hint.stringValue = message ?? ""
            let showHint = message != nil
            if hint.isHidden == showHint {
                hint.isHidden = !showHint
                let offset: CGFloat = hint.isHidden ? 0 : hint.frame.height + 4
                if let window {
                    var rect = window.frame
                    let height = compactHeight + offset
                    rect.origin.y += rect.height - height
                    rect.size.height = height
                    window.setFrame(rect,display:true)
                }
            }
            save.isEnabled = !value.isEmpty && value != initial && message == nil
        }
    }
}
