import SwiftUI
import UniformTypeIdentifiers

struct ListExportButton: View {
    let label: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action:action) {
            Image(systemName:"square.and.arrow.up")
                .font(.system(size:13,weight:.regular))
                .frame(width:20,height:20).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(disabled).help(label).accessibilityLabel(label)
    }
}

extension Reader {
    func flushAnnotations() -> Bool {
        for controller in [sourceView.highlights, second.highlights] {
            if let editor = controller.editor, !editor.flush() { return false }
        }
        return true
    }

    func showSavedFile(_ url:URL) {
        showNotice("已保存 " + url.lastPathComponent, action:.reveal(url))
    }

    func previewExport(_ request: WritingExport) {
        Task {
            do {
                let text = try await Task.detached(priority:.userInitiated) { try request.render() }.value
                switch try ExportPreview.present(request,text:text) {
                case .saved(let url): showSavedFile(url)
                case .copied: showNotice("已复制到剪贴板")
                case .cancelled: break
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}

@MainActor enum ExportPreview {
    enum Result { case saved(URL), copied, cancelled }

    @discardableResult static func present(_ request: WritingExport, text: String, board: NSPasteboard = .general) throws -> Result {
        let title, detail: String
        switch request.content {
        case .references(let items):
            title = "导出论文引用"
            detail = "BibTeX · \(items.count) 篇论文，请核对作者、年份与出处。"
        case .annotations(let marks,_):
            title = "导出批注与备注"
            detail = "Markdown · \(marks.count) 条批注，分享前请检查个人备注。"
        case .article(_,let notes):
            title = notes.first?.isQuick == true ? "导出速读" : "导出精读"
            detail = "Markdown · \(notes.count) 节，交互图解请使用 HTML 导出。"
        }
        let content = PreviewContent(title:title,detail:detail,text:text,bib:request.bib)
        let window = AppDialog.makePanel(title,size:content.frame.size)
        window.contentView = content
        window.initialFirstResponder = content.preview
        AppDialog.position(window)
        let response = NSApp.runModal(for:window)
        window.orderOut(nil)
        switch response {
        case .OK:
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension:request.ext) ?? .plainText]
            panel.nameFieldStringValue = request.filename
            guard panel.runModal() == .OK, let destination = panel.url else {return .cancelled}
            try text.write(to:destination,atomically:true,encoding:.utf8)
            return .saved(destination)
        case .copyText:
            board.clearContents()
            guard board.setString(text,forType:.string) else {throw ReaderError("复制失败，请重试。")}
            return .copied
        default: return .cancelled
        }
    }
}

private extension NSApplication.ModalResponse {
    static let copyText = NSApplication.ModalResponse(rawValue:1002)
}

@MainActor private final class PreviewContent: NSView {
    let preview = NSTextView()
    private let save = NSButton(title:"保存文件…",target:nil,action:nil)
    private let copyButton = NSButton(title:"复制",target:nil,action:nil)

    init(title:String, detail:String, text:String, bib:Bool) {
        super.init(frame:.zero)
        let textBox = RoundedTextBox(frame:NSRect(x:22,y:64,width:490,height:290))
        let scroll = textBox.scroll
        preview.frame = scroll.contentView.bounds
        preview.isEditable = false
        preview.isRichText = false
        preview.isSelectable = true
        preview.textContainerInset = NSSize(width:6,height:9)
        preview.font = bib ? .monospacedSystemFont(ofSize:12,weight:.regular) : .systemFont(ofSize:14)
        preview.autoresizingMask = [.width]
        preview.isVerticallyResizable = true
        preview.textContainer?.widthTracksTextView = true
        preview.setAccessibilityLabel("导出内容预览")
        preview.string = text
        if let container = preview.textContainer, let layout = preview.layoutManager {
            layout.ensureLayout(for:container)
            let height = ceil(layout.usedRect(for:container).height) + 2 * preview.textContainerInset.height
            textBox.setFrameSize(NSSize(width:490,height:min(290,max(140,height+2))))
            preview.setFrameSize(NSSize(width:scroll.contentSize.width,height:max(scroll.contentSize.height,height)))
        }
        preview.setSelectedRange(NSRange(location:0,length:0))
        scroll.documentView = preview
        setFrameSize(NSSize(width:534,height:textBox.frame.maxY+92))
        AppDialog.addHeading(title,detail,to:self)
        addSubview(textBox)
        let cancel = NSButton(title:"取消",target:nil,action:nil)
        for (i,button) in [save,cancel,copyButton].enumerated() {
            button.frame = NSRect(x:[410,322,22][i],y:18,width:i == 0 ? 102:78,height:32)
            button.target = self
            button.action = #selector(finish(_:))
            addSubview(button)
        }
        save.keyEquivalent = "\r"
        cancel.keyEquivalent = "\u{1b}"
    }

    required init?(coder:NSCoder) {nil}

    @objc private func finish(_ sender:NSButton) {
        NSApp.stopModal(withCode:sender === save ? .OK : sender === copyButton ? .copyText : .cancel)
    }
}
