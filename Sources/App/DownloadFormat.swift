import AppKit

enum DownloadFormat: Int, CaseIterable {
    case original, chinese, quick, deep, quickMD, deepMD, annotations, bibtex
    var html:Bool { self == .quick || self == .deep }
    var title:String {
        switch self {
        case .original: return "原文"
        case .chinese: return "中文译文"
        case .quick: return "速读"
        case .deep: return "精读"
        case .quickMD,.deepMD: return "Markdown"
        case .annotations: return "批注与备注 · Markdown"
        case .bibtex: return "论文引用 · BibTeX"
        }
    }
    var filenameSuffix:String {
        let suffix: String
        switch self {
        case .original,.bibtex: suffix = ""
        case .quickMD: suffix = " - 速读"
        case .deepMD: suffix = " - 精读"
        case .annotations: suffix = " - 批注"
        default: suffix = " - " + self.title
        }
        return suffix
    }
    func filename(_ title:String)->String {
        let ext = self == .bibtex ? "bib" : [.quickMD,.deepMD,.annotations].contains(self) ? "md" : html ? "html" : "pdf"
        return WritingExport.filename(title,ext:ext,suffix:filenameSuffix)
    }

    var symbol: String {
        switch self {
        case .annotations: return "highlighter"
        case .bibtex: return "quote.opening"
        case .quickMD,.deepMD: return "text.alignleft"
        default: return html ? "globe" : "doc.richtext"
        }
    }
}
