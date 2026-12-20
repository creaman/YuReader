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
        let alert = make(title, detail)
        let save = alert.addButton(withTitle:action)
        alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"
        let editor = NameEditor(initial:initial, placeholder:placeholder, save:save, cancel:alert.buttons[1], validate:validate)
        editor.alert = alert
        alert.accessoryView = editor
        alert.window.initialFirstResponder = editor.field
        guard alert.runModal() == .alertFirstButtonReturn, save.isEnabled else { return nil }
        return editor.value
    }

    private final class NameEditor: NSView, NSTextFieldDelegate {
        weak var alert: NSAlert?
        let field = NSTextField()
        private let hint = NSTextField(labelWithString:"")
        private let save: NSButton
        private let cancel: NSButton
        private let initial: String
        private let validate: (String) -> String?
        var value: String { field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines) }

        init(initial: String, placeholder: String, save: NSButton, cancel: NSButton,
             validate: @escaping (String) -> String?) {
            self.initial = initial
            self.save = save
            self.cancel = cancel
            self.validate = validate
            super.init(frame:NSRect(x:0,y:0,width:264,height:28))
            field.frame = NSRect(x:0,y:0,width:264,height:26)
            field.bezelStyle = .roundedBezel
            field.placeholderString = placeholder
            field.setAccessibilityLabel(placeholder)
            field.stringValue = initial
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
            field.delegate = self
            hint.frame = NSRect(x:0,y:0,width:264,height:16)
            hint.font = .preferredFont(forTextStyle:.caption1)
            hint.textColor = .systemRed
            addSubview(field)
            hint.isHidden = true
            addSubview(hint)
            update()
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
                field.setFrameOrigin(NSPoint(x:0,y:offset))
                setFrameSize(NSSize(width:frame.width,height:field.frame.maxY + 2))
                // NSAlert keeps the top edge fixed as the accessory grows below the field.
                alert?.layout()
            }
            save.isEnabled = !value.isEmpty && value != initial && message == nil
        }
    }
}
