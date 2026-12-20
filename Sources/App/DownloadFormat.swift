import AppKit

enum DownloadFormat: Int, CaseIterable {
    case original, chinese, quick, deep
    var html:Bool { self == .quick || self == .deep }
    var title:String {
        switch self {
        case .original: return "原文"
        case .chinese: return "中文译文"
        case .quick: return "速读"
        case .deep: return "精读"
        }
    }
    func filename(_ title:String)->String {
        let name=title.replacingOccurrences(of:"/",with:"-")
        return name+(self == .original ? "":" - "+self.title)+(html ? ".html":".pdf")
    }

    var symbol: String { html ? "globe" : "doc.richtext" }
}
