import SwiftUI

extension StorageSettings {
    func transfer(restore: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = !restore
        panel.message = restore ? "选择包含 manifest.json 的柚读备份文件夹。" : "选择保存位置。将创建独立的未加密备份文件夹，请妥善保管。"
        panel.prompt = restore ? "选择备份" : "创建备份"
        guard panel.runModal() == .OK, let url = panel.url else {return}
        if restore {
            do { try LibraryBackup.checkBackupFolder(url) }
            catch { state.message = error.localizedDescription; return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "用「\(url.lastPathComponent)」替换当前论文库？"
            alert.informativeText = "请只使用可信备份。校验通过后保留当前库副本，替换全部论文并退出。重新打开后可按需重建知识库。模型设置和问答记录不变。"
            alert.addButton(withTitle:"取消")
            alert.addButton(withTitle:"恢复并退出").hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else {return}
        }
        guard !busy, !reader.chat.busy, reader.infoDraft == nil else {
            state.message = "请先结束编辑、导入或后台任务。"
            return
        }
        if restore && (!reader.queue.jobs.isEmpty || !form.keys.isEmpty || form.draft != reader.prefs) {
            state.message = "请先保存设置并清空任务列表（包括失败任务）。"
            return
        }
        do {
            if restore && FileManager.default.fileExists(atPath:Library.tasks.path) {
                guard try JSONDecoder().decode([Job].self,from:Data(contentsOf:Library.tasks)).isEmpty else {
                    throw ReaderError("有未处理的任务记录，请先检查任务队列。")
                }
            }
        } catch { state.message = error.localizedDescription; return }
        reader.sourceView.highlights.closeEditor()
        reader.second.highlights.closeEditor()
        reader.remember()
        state.message = ""
        reader.transferring = true
        let progress = NSAlert()
        progress.messageText = restore ? "正在校验并恢复论文库…" : "正在复制并校验论文库…"
        progress.informativeText = "请保持磁盘连接。"
        let spinner = NSProgressIndicator()
        spinner.style = .bar
        spinner.isIndeterminate = true
        spinner.frame.size = NSSize(width:240,height:16)
        spinner.startAnimation(nil)
        progress.accessoryView = spinner
        progress.addButton(withTitle:"请稍候").isEnabled = false
        let window = progress.window
        window.standardWindowButton(.closeButton)?.isEnabled = false
        // The modal event loop keeps the UI responsive and excludes edits from all windows.
        var result: Result<URL?,Error>?
        DispatchQueue.global(qos:.userInitiated).async {
            let outcome = Result<URL?,Error> {
                if restore {return try LibraryBackup.restore(url,to:Library.papers)}
                return try LibraryBackup.export(Library.papers,into:url)
            }
            DispatchQueue.main.async {
                result = outcome
                NSApp.stopModal()
            }
        }
        while result == nil { NSApp.runModal(for:window) }
        window.orderOut(nil)
        defer { reader.transferring = false }
        switch result {
        case .success(let location):
            if restore {
                reader.current = nil
                let alert = NSAlert()
                alert.messageText = "已恢复论文库"
                alert.informativeText = "请重新打开柚读。" + (location.map { "原库副本保存在\n"+$0.path } ?? "")
                alert.addButton(withTitle:"退出")
                if location != nil {alert.addButton(withTitle:"显示原库并退出")}
                if alert.runModal() == .alertSecondButtonReturn, let location {
                    NSWorkspace.shared.activateFileViewerSelecting([location])
                }
                reader.transferring = false
                NSApp.terminate(nil)
            } else if let location {
                state.message = "备份已校验 · "+location.lastPathComponent
                NSWorkspace.shared.activateFileViewerSelecting([location])
            }
        case .failure(let error): state.message = "操作未完成 · "+error.localizedDescription
        case nil: break
        }
    }
}
