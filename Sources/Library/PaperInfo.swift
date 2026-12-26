import SwiftUI
import PDFKit

enum IdentifierKind {
    case doi, arxiv
    var label:String { self == .doi ? "DOI" : "arXiv" }

    func value(_ raw:String) -> String? {
        let prefix = self == .doi ? #"^(?:doi:\s*|https?://(?:dx\.)?doi\.org/)"# :
            #"^(?:arxiv:\s*|https?://(?:www\.)?arxiv\.org/(?:abs|pdf)/)"#
        var value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:prefix,with:"",options:[.regularExpression,.caseInsensitive])
        if self == .arxiv && value.lowercased().hasSuffix(".pdf") {value.removeLast(4)}
        let pattern = self == .doi ? #"^10\.[0-9]{4,9}/[^\s<>]+$"# :
            #"^(?:[0-9]{2}(?:0[1-9]|1[0-2])\.[0-9]{4,5}|[A-Za-z-]+(?:\.[A-Za-z]+)?/[0-9]{7})(?:v[1-9][0-9]*)?$"#
        guard value.count<=512, value.range(of:pattern,options:.regularExpression) != nil,
              !value.split(separator:"/").contains(where:{$0==".." || $0=="."}) else {return nil}
        return value
    }
    func url(_ input:String) -> URL? {
        guard let id=value(input) else {return nil}
        var link=URLComponents()
        link.scheme="https"
        link.host=self == .doi ? "doi.org":"arxiv.org"
        link.path=(self == .doi ? "/" : "/abs/")+id
        return link.url
    }
    @discardableResult func copy(_ input:String,to board:NSPasteboard) -> Bool {
        guard let id=value(input) else {return false}
        board.clearContents()
        return board.setString(id,forType:.string)
    }
}

struct PaperSummary {
    let caption, index:String
    let arxivID, doiID: String?
    let year:Int?
    let imported:Date?
    init(_ paper:Paper,_ record:PaperMetadata?) {
        arxivID = record?.downloadedID ?? record?.arxiv?.text
        doiID = record?.doi?.text
        imported=record?.importedAt
        self.year=Int(record?.year?.text ?? "")
        let authors=record?.authors?.text ?? ""
        let names=authors.components(separatedBy:CharacterSet(charactersIn:",，、;；")).filter{!$0.trimmingCharacters(in:.whitespaces).isEmpty}
        var author=names.first?.trimmingCharacters(in:.whitespaces) ?? ""
        if author.count>22 {author=String(author.prefix(20))+"…"}
        else if names.count>1 {author+=" 等"}
        let venue=record?.venue?.text ?? "", year=record?.year?.text ?? ""
        let detail=[author,year,venue].filter{!$0.isEmpty}.joined(separator:" · ")
        caption=detail.isEmpty ? "\(paper.pages) 页":detail
        let values=[paper.title,record?.title?.text,authors,year,venue,record?.doi?.text,record?.arxiv?.text,record?.originalFilename]
        index=Self.fold(values.compactMap{$0}.joined(separator:"\n"))
    }
    static func fold(_ input:String)->String {
        input.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:.current)
    }
}

struct InfoDraft:Identifiable {
    let paper:Paper
    var id:String {paper.id}
    let original:PaperMetadata
    var title,authors,year,venue,doi,arxiv,abstract:String
    init(_ paper:Paper, _ record:PaperMetadata) {
        self.paper=paper
        original=record
        title=paper.title
        authors=record.authors?.text ?? ""
        year=record.year?.text ?? ""
        venue=record.venue?.text ?? ""
        doi=record.doi?.text ?? ""
        arxiv=record.arxiv?.text ?? ""
        abstract=record.abstract?.text ?? ""
    }
    mutating func validate() throws {
        title=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty else {throw ReaderError("请输入论文标题。")}
        year=year.trimmingCharacters(in:.whitespacesAndNewlines)
        if !year.isEmpty && year.range(of:#"^[1-9][0-9]{3}$"#,options:.regularExpression)==nil {
            throw ReaderError("发表年份应为四位数字。")
        }
        func normalized(_ kind:IdentifierKind,_ input:String,_ previous:String?) throws -> String {
            if input==previous {return input}
            if input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return ""}
            guard let value=kind.value(input) else {throw ReaderError("请检查 \(kind.label) 编号或链接。")}
            return value
        }
        doi=try normalized(.doi,doi,original.doi?.text)
        arxiv=try normalized(.arxiv,arxiv,original.arxiv?.text)
    }
    mutating func supplement(from record:PaperMetadata) -> Int {
        var n=0
        func fill(_ key:WritableKeyPath<InfoDraft,String>,_ field:WritableKeyPath<PaperMetadata,PaperMetadata.Value?>) {
            guard original[keyPath:field]==nil, let value=record[keyPath:field],
                  self[keyPath:key].isEmpty || (key == \InfoDraft.title && title==paper.title) else {return}
            self[keyPath:key]=value.text
            n+=1
        }
        fill(\.title,\.title)
        fill(\.authors,\.authors)
        fill(\.year,\.year)
        fill(\.venue,\.venue)
        fill(\.doi,\.doi)
        fill(\.arxiv,\.arxiv)
        fill(\.abstract,\.abstract)
        return n
    }

    func extract() async throws -> PaperMetadata {
        try await Task.detached(priority:.userInitiated) {
            guard let pdf=PDFDocument(url:paper.original),!pdf.isLocked else {throw ReaderError("原文不可用。")}
            var record=FrontMatter.extract(pdf,filename:original.originalFilename,imported:original.importedAt)
            if let cached=MetadataStore.cachedText(paper) { FrontMatter.parse(cached,source:.parsed,into:&record) }
            return record
        }.value
    }

    func apply(to m:inout PaperMetadata) {
        func change(_ key:WritableKeyPath<PaperMetadata,PaperMetadata.Value?>,_ value:String) {
            let old=key == \PaperMetadata.title ? paper.title : original[keyPath:key]?.text ?? ""
            if old != value {
                m[keyPath:key] = .init(text:value.trimmingCharacters(in:.whitespacesAndNewlines),source:.manual)
            }
        }
        change(\.title,title)
        change(\.authors,authors)
        change(\.year,year)
        change(\.venue,venue)
        change(\.doi,doi)
        change(\.arxiv,arxiv)
        change(\.abstract,abstract)
    }
}

extension Paper {
    // The sidecar is authoritative for edited titles, also after a restart.
    func displaying(_ record:PaperMetadata?) -> Paper {
        guard let title=record?.title, (title.source == .manual || title.source == .arxiv), !title.text.isEmpty else {return self}
        return Paper(id:id,title:title.text,pages:pages)
    }
}

extension Reader {
    func refreshSummary(_ paper:Paper, record:PaperMetadata?) {
        guard let i=papers.firstIndex(where:{$0.id==paper.id}) else {return}
        let item=papers[i].displaying(record)
        if item.title != papers[i].title {papers[i]=item; marks.rename(item)}
        summaries[item.id]=PaperSummary(item,record)
    }

    func openInfo(_ item:Paper) {
        do {
            guard let record=try MetadataStore.load(item) else {throw ReaderError("未找到论文信息，请重新导入原始 PDF。")}
            infoDraft=InfoDraft(item,record)
        } catch {self.error=error.localizedDescription}
    }

    func saveInfo(_ draft:InfoDraft) throws {
        var input=draft
        try input.validate()
        guard canEditLibrary(), let item=papers.first(where:{$0.id==draft.id}) else {throw ReaderError("论文已不在库中。")}
        guard let saved=try MetadataStore.update(item,{ input.apply(to:&$0) }) else {throw ReaderError("无法读取论文信息。")}
        refreshSummary(item,record:saved)
    }
}
