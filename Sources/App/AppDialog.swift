import SwiftUI

struct DialogHeading: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment:.center,spacing:16) {
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:56,height:56)
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.headline).fixedSize(horizontal:false,vertical:true)
                if !detail.isEmpty {
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            Spacer(minLength:0)
        }
    }
}

@MainActor enum AppDialog {
    static func addActions(_ buttons:[NSButton], to view:NSView) {
        let inset:CGFloat = 22
        let gap:CGFloat = 8
        let slot = (view.bounds.width - 2*inset + gap) / CGFloat(buttons.count) - gap
        for (i,button) in buttons.enumerated() {
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.frame = NSRect(x:inset+CGFloat(i)*(slot+gap),y:16,width:slot,height:32)
            if button.hasDestructiveAction { button.contentTintColor = .systemRed }
            view.addSubview(button)
        }
    }

    // Explicit response codes keep button semantics independent of visual order.
    @MainActor final class Message: NSObject {
        private let title: String
        private let subtitle: String
        private let detail: String
        private var buttons: [NSButton] = []
        var accessoryView: NSView?

        init(_ title:String, _ detail:String, subtitle:String) {
            self.title = title
            self.detail = detail
            self.subtitle = subtitle
        }

        @discardableResult func addButton(withTitle label:String) -> NSButton {
            let button = NSButton(title:label,target:self,action:#selector(finish(_:)))
            button.tag = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + buttons.count
            buttons.append(button)
            return button
        }

        @objc private func finish(_ sender:NSButton) {
            NSApp.stopModal(withCode:.init(rawValue:sender.tag))
        }

        private func content() -> NSView {
            let width:CGFloat = 420
            let inner = width - 44
            let view = NSView()
            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 14
            let icon = NSImageView(image:NSApp.applicationIconImage)
            icon.imageScaling = .scaleProportionallyUpOrDown
            let iconSize:CGFloat = 56
            icon.widthAnchor.constraint(equalToConstant:iconSize).isActive = true
            icon.heightAnchor.constraint(equalToConstant:iconSize).isActive = true

            func label(_ text:String, width:CGFloat, heading:Bool = false, secondary:Bool = false) -> NSTextField {
                let field = NSTextField(wrappingLabelWithString:text)
                field.alignment = .left
                field.font = heading ? .preferredFont(forTextStyle:.headline) : .systemFont(ofSize:13)
                field.textColor = secondary ? .secondaryLabelColor : .labelColor
                field.lineBreakMode = .byWordWrapping
                field.preferredMaxLayoutWidth = width
                field.widthAnchor.constraint(equalToConstant:width).isActive = true
                field.isSelectable = !heading
                return field
            }
            let textWidth = inner - iconSize - 16
            let labels = NSStackView()
            labels.orientation = .vertical
            labels.alignment = .leading
            labels.spacing = 4
            labels.addArrangedSubview(label(title,width:textWidth,heading:true))
            if !subtitle.isEmpty {
                labels.addArrangedSubview(label(subtitle,width:textWidth,secondary:true))
            }
            let header = NSStackView(views:[icon,labels])
            header.alignment = .centerY
            header.spacing = 16
            stack.addArrangedSubview(header)
            if !detail.isEmpty { stack.addArrangedSubview(label(detail,width:inner)) }
            if let accessoryView {
                if accessoryView is NSProgressIndicator {
                    accessoryView.widthAnchor.constraint(equalToConstant:inner).isActive = true
                }
                stack.addArrangedSubview(accessoryView)
            }
            let height = ceil(stack.fittingSize.height)
            let maxHeight = max(180,min(420,(NSApp.keyWindow?.screen?.visibleFrame.height ?? 700)-160))
            let bodyHeight = min(height,maxHeight)
            stack.frame = NSRect(x:22,y:64,width:inner,height:height)
            if height > bodyHeight {
                let scroll = NSScrollView(frame:NSRect(x:22,y:64,width:inner,height:bodyHeight))
                scroll.drawsBackground = false
                scroll.hasVerticalScroller = true
                scroll.autohidesScrollers = true
                let document = NSView(frame:NSRect(x:0,y:0,width:inner,height:height))
                stack.setFrameOrigin(.zero)
                document.addSubview(stack)
                scroll.documentView = document
                scroll.contentView.scroll(to:NSPoint(x:0,y:height-bodyHeight))
                view.addSubview(scroll)
            } else {
                view.addSubview(stack)
            }
            view.setFrameSize(NSSize(width:width,height:bodyHeight+86))
            let primary = buttons.firstIndex { $0.keyEquivalent != "\u{1b}" && !$0.hasDestructiveAction }
            var ordered = buttons
            if let primary { ordered.append(ordered.remove(at:primary)) }
            if ordered.count == 3, let cancel = ordered.firstIndex(where: { $0.keyEquivalent == "\u{1b}" }) {
                ordered.insert(ordered.remove(at:cancel),at:1)
            }
            AppDialog.addActions(ordered,to:view)
            return view
        }

        lazy var window: NSPanel = {
            let view = content()
            let panel = AppDialog.makePanel(title,size:view.frame.size)
            panel.contentView = view
            panel.initialFirstResponder = buttons.first { $0.keyEquivalent == "\u{1b}" } ?? buttons.first
            AppDialog.position(panel)
            return panel
        }()

        @discardableResult func runModal() -> NSApplication.ModalResponse {
            defer { window.orderOut(nil) }
            return NSApp.runModal(for:window)
        }
    }

    static func make(_ title: String, _ detail: String, subtitle:String = "") -> Message {
        Message(title,detail,subtitle:subtitle)
    }

    static func notify(_ detail: String, title: String = "操作未完成") {
        let alert = make(title, detail)
        alert.addButton(withTitle:"好").keyEquivalent = "\r"
        alert.runModal()
    }

    static func confirm(_ title: String, _ detail: String, subtitle:String = "", action: String,
                        destructive: Bool = true, accessory: NSView? = nil) -> Bool {
        let alert = make(title, detail, subtitle:subtitle)
        alert.accessoryView = accessory
        alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"
        let button = alert.addButton(withTitle:action)
        button.hasDestructiveAction = destructive
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func confirmAnnotationRemoval() -> Bool {
        confirm("删除这条批注吗？","高亮和备注将一起删除，可在当前论文中按 ⌘Z 撤销。",action:"删除")
    }

    static func makePanel(_ title:String, size:NSSize) -> NSPanel {
        let panel = NSPanel(contentRect:NSRect(origin:.zero,size:size),
                            styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
        panel.title = title
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        return panel
    }

    static func position(_ panel:NSPanel) {
        panel.center()
        if let parent = NSApp.keyWindow {
            panel.setFrameOrigin(NSPoint(x:parent.frame.midX-panel.frame.width/2,y:parent.frame.midY-panel.frame.height/2))
        }
        panel.setFrameOrigin(panel.constrainFrameRect(panel.frame,to:panel.screen).origin)
    }

    static func addHeading(_ title:String, _ detail:String, to view:NSView) {
        let heading = NSHostingView(rootView:DialogHeading(title:title,detail:detail))
        heading.frame = NSRect(x:22,y:view.bounds.height-78,width:view.bounds.width-44,height:56)
        heading.autoresizingMask = [.width,.minYMargin]
        view.addSubview(heading)
    }

    static func input(_ title: String, detail: String = "", placeholder: String,
                      initial: String = "", action: String = "保存",
                      validate: @escaping (String) -> String? = { _ in nil }) -> String? {
        let panel = makePanel(title,size:NSSize(width:420,height:182))
        let editor = NameEditor(initial:initial,placeholder:placeholder,action:action,validate:validate)
        panel.contentView = editor
        editor.configure(title,detail)
        panel.initialFirstResponder = editor.field
        position(panel)
        defer { panel.orderOut(nil) }
        guard NSApp.runModal(for:panel) == .OK, editor.save.isEnabled else { return nil }
        return editor.value
    }

    private final class NameEditor: NSView, NSTextFieldDelegate {
        private let compactHeight:CGFloat = 182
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
            super.init(frame:NSRect(x:0,y:0,width:420,height:182))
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
            AppDialog.addHeading(title,detail,to:self)
            let label = NSTextField(labelWithString:"名称")
            label.frame = NSRect(x:22,y:68,width:60,height:18)
            label.autoresizingMask = .minYMargin
            addSubview(label)
            field.autoresizingMask = .minYMargin
            AppDialog.addActions([cancel,save],to:self)
            for button in [cancel,save] {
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

@MainActor final class RoundedTextBox: NSView {
    let scroll = NSScrollView()

    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        scroll.frame = bounds.insetBy(dx:1,dy:1)
        scroll.autoresizingMask = [.width,.height]
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 7
        scroll.layer?.cornerCurve = .continuous
        scroll.layer?.masksToBounds = true
        addSubview(scroll)
        updateBorder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    private func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(dark ? 0.24:0.16).cgColor
        }
    }

    required init?(coder:NSCoder) { nil }
}
