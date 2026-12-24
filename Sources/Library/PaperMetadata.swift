import PDFKit

struct PaperMetadata: Codable, Equatable {
    enum Source:String,Codable { case pdf, firstPage, filename, parsed, manual, arxiv }
    struct Value:Codable,Equatable {
        let text:String
        let source:Source
    }
    let originalFilename:String
    let importedAt:Date
    var downloadedID: String?
    var title, authors, year, venue, doi, arxiv, abstract:Value?

    mutating func fill(_ key:WritableKeyPath<Self,Value?>, _ text:String?, _ source:Source) {
        guard self[keyPath:key] == nil, let text, !text.isEmpty else {return}
        self[keyPath:key] = Value(text:text,source:source)
    }
}

extension Paper {
    var metadataURL:URL {directory.appendingPathComponent("metadata.json")}
}

// Serialize read-modify-write across import, OCR, layout parsing and local edits.
enum MetadataStore {
    static let changed=Notification.Name("YuReader.metadataChanged")
    private static let lock = NSLock()

    static func load(_ paper:Paper) throws -> PaperMetadata? {
        do {return try JSONDecoder().decode(PaperMetadata.self,from:Data(contentsOf:paper.metadataURL))}
        catch let e as CocoaError where e.code == .fileReadNoSuchFile {return nil}
        catch {throw ReaderError("无法读取论文信息。已保留原始记录，请检查文件权限或从备份恢复。")}
    }

    @discardableResult static func update(_ paper:Paper, initial:PaperMetadata? = nil,
                                         _ edit:(inout PaperMetadata)->Void) throws -> PaperMetadata? {
        lock.lock()
        defer {lock.unlock()}
        let stored=try load(paper)
        guard var record=stored ?? initial else {return nil}
        edit(&record)
        if record != stored {try Library.save(record,to:paper.metadataURL)}
        return record
    }

    private struct FirstPage:Decodable {
        let page:ParsedPage?
        private enum Keys:String,CodingKey {case pages}
        init(from decoder:Decoder) throws {
            var pages:UnkeyedDecodingContainer
            if let container=try? decoder.container(keyedBy:Keys.self) {
                pages=try container.nestedUnkeyedContainer(forKey:.pages)
            } else {pages=try decoder.unkeyedContainer()}
            page=pages.isAtEnd ? nil:try pages.decode(ParsedPage.self)
        }
    }

    static func cachedText(_ paper:Paper) -> String? {
        for url in [paper.layoutCache,paper.directory.appendingPathComponent("scan-v1.json")] {
            guard let data=try? Data(contentsOf:url,options:.mappedIfSafe),
                  let page=try? JSONDecoder().decode(FirstPage.self,from:data).page,
                  !page.text.isEmpty else {continue}
            return String(page.text.prefix(16000))
        }
        return nil
    }

    static func supplement(_ paper:Paper, page:ParsedPage?) {
        guard let page, !page.text.isEmpty else {return}
        do {
            let result=try update(paper) { record in
                FrontMatter.parse(String(page.text.prefix(16000)),source:.parsed,into:&record)
            }
            if result != nil {NotificationCenter.default.post(name:changed,object:paper)}
        } catch {Journal.write("未能补充论文信息，已保留原记录")}
    }
}

enum FrontMatter {
    typealias Value = PaperMetadata.Value
    private struct Line {
        let text:String
        let size, top:CGFloat
    }
    private static func clean(_ s:String) -> String {
        s.precomposedStringWithCompatibilityMapping.split(whereSeparator:\.isWhitespace).joined(separator:" ")
    }
    private static func capture(_ pattern:String,_ text:String) -> String? {
        guard let regex=try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive]),
              let match=regex.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),
              let r=Range(match.range(at:1),in:text) else {return nil}
        return String(text[r])
    }
    private static func titleCandidate(_ s:String)->Bool {
        (4...320).contains(s.count) && s.filter(\.isLetter).count >= 4 &&
        capture(#"(^untitled|^无标题|^microsoft (?:word|powerpoint)|^arxiv:|^https?://|^doi:|^published as |^proceedings of |^abstract\b|^摘要|\.pdf$|\.docx?$|\.tex$|@|©)"#,s)==nil
    }
    private static func authorCandidate(_ s:String)->Bool {
        (2...300).contains(s.count) && s.contains(where:\.isLetter) &&
        capture(#"(@|https?:|university|institute|department|school of|laboratory|大学|学院|研究所|anonymous|unknown|administrator|^user$|^admin$|^abstract|^摘要|^introduction|^keywords|^published|^received|^preprint|^arxiv:)"#,s)==nil
    }
    private static func layout(_ page:PDFPage)->[Line] {
        let box=page.bounds(for:.cropBox)
        return Analysis.lines(page).prefix(100).compactMap { selection in
            let bounds=selection.bounds(for:page)
            let top=box.maxY-bounds.maxY
            guard top>=0,top<box.height*0.45,bounds.height<box.height*0.09,
                  let text=selection.string else {return nil}
            let value=clean(text)
            guard !value.isEmpty, !value.lowercased().hasPrefix("arxiv:") else {return nil}
            let a=selection.attributedString
            let size=(a?.length ?? 0)>0 ? (a?.attribute(.font,at:0,effectiveRange:nil) as? NSFont)?.pointSize:nil
            return Line(text:value,size:size ?? bounds.height,top:top)
        }
    }

    private static func headline(_ lines:[Line],into m:inout PaperMetadata) {
        let candidates=lines.indices.prefix(14).filter {titleCandidate(lines[$0].text)}
        guard let i=candidates.max(by:{lines[$0].size<lines[$1].size}) else {return}
        let first=lines[i]
        guard first.size>=10 else {return}
        var end=i, title=first.text
        while end+1<lines.count && end-i<3 {
            let next=lines[end+1], gap=next.top-lines[end].top
            guard gap>0, gap<first.size*1.6,
                  next.size>=first.size*(title.hasSuffix("-") ? 0.76:0.94),
                  next.size<=first.size*1.08, !next.text.contains("@"),
                  !next.text.lowercased().hasPrefix("author") else {break}
            title += (title.hasSuffix("-") ? "":" ")+next.text
            end+=1
        }
        title=title.trimmingCharacters(in:CharacterSet(charactersIn:"*∗†‡ "))
        if titleCandidate(title) {m.fill(\.title,title,.firstPage)}
        guard m.authors==nil, end+1<lines.count else {return}
        let author=lines[end+1]
        guard author.top>lines[end].top,author.top-lines[end].top<first.size*5 else {return}
        let row=lines.dropFirst(end+1).prefix{abs($0.top-author.top)<4}.map(\.text).joined(separator:" ")
        let names=clean(row.replacingOccurrences(of:#"(?i)^authors?\(s\):\s*|[∗†‡*]|\d+(?:,\d+)*"#,with:"",options:.regularExpression))
        if authorCandidate(names), names.count<=200,
           capture(#"(^\p{Lu}[\p{L}.'’-]*\s+\p{Lu}|^[\p{Han}]{2,4}(?:[,，、\s]|$))"#,names) != nil {
            m.fill(\.authors,names,.firstPage)
        }
    }

    static func parse(_ raw:String, source:PaperMetadata.Source, into m:inout PaperMetadata) {
        let text=raw.precomposedStringWithCompatibilityMapping
        let head=String(text.prefix(4500)).components(separatedBy:"\nReferences").first ?? ""
        let axPattern=#"(?:arxiv\s*:\s*|arxiv\.org/(?:abs|pdf)/)((?:\d{4}\.\d{4,5}|[a-z-]+(?:\.[a-z]+)?/\d{7})(?:v\d+)?)(?![\w])"#
        m.fill(\.arxiv,capture(axPattern,head),source)
        let doi=capture(#"(?:doi\s*:?\s*|doi\.org/)(10\.\d{4,9}/[-._;()/:\w]+)"#,head)
        m.fill(\.doi,doi?.trimmingCharacters(in:CharacterSet(charactersIn:".,;")),source)
        let line=capture(#"(?m)^\s*(?:published (?:as a conference paper )?(?:at|in)|proceedings of(?: the)?|source:)\s*([^\n]{3,180})"#,head)
        if let line {
            m.fill(\.year,capture(#"\b((?:19|20)\d{2})\b"#,line),source)
            let venue=line.replacingOccurrences(of:#"(?i)(?:,\s*(?:vol\.?|pp\.?)|\s+(?:19|20)\d{2}).*$"#,with:"",options:.regularExpression)
            m.fill(\.venue,clean(venue),source)
        }
        if let meeting=capture(#"(?m)(第[一二三四五六七八九十百\d]+届[^\n，,]{2,40}?(?:大会|会议))论文集"#,text) {
            m.fill(\.venue,meeting,source)
            m.fill(\.year,capture(#"论文集[^\n]{0,80}?((?:19|20)\d{2})年"#,text),source)
        }
        if let body=capture(#"(?ims)^[ \t]*(?:abstract|摘\s*要)\b[.:\s—-]+(.{40,3500}?)(?=\n\s*(?:key\s*words|关键词|关键字|(?:1|I)\s*[.、]?\s*(?:introduction|引言|绪论)|introduction\b)|\z)"#,text) {
            m.fill(\.abstract,clean(body),source)
        }
        if source == .parsed {
            let lines=text.split(separator:"\n").prefix(12).map {clean(String($0))}
            if let i=lines.firstIndex(where:{ $0.lowercased().hasPrefix("abstract") || $0.hasPrefix("摘要") }),
               i>0, let line=lines.first, titleCandidate(line), line.count>=10 {
                m.fill(\.title,line,.parsed)
            }
        }
    }

    static func extract(_ pdf:PDFDocument, filename:String, imported:Date)->PaperMetadata {
        var m=PaperMetadata(originalFilename:filename,importedAt:imported)
        let attrs=pdf.documentAttributes
        if let title=attrs?[PDFDocumentAttribute.titleAttribute] as? String, titleCandidate(clean(title)) {
            m.fill(\.title,clean(title),.pdf)
        }
        if let authors=attrs?[PDFDocumentAttribute.authorAttribute] as? String,authorCandidate(clean(authors)) {
            m.fill(\.authors,clean(authors),.pdf)
        }
        let tags=[PDFDocumentAttribute.subjectAttribute,.keywordsAttribute].compactMap { key in
            (attrs?[key] as? String) ?? (attrs?[key] as? [String])?.joined(separator:" ")
        }
        parse(tags.joined(separator:"\n"),source:.pdf,into:&m)
        if let page=pdf.page(at:0), let raw=page.string, !raw.isEmpty {
            headline(layout(page),into:&m)
            parse(String(raw.prefix(16000)),source:.firstPage,into:&m)
        }
        m.fill(\.arxiv,capture(#"^(?:arxiv[-_ ]?)?(\d{4}\.\d{4,5}(?:v\d+)?)\.pdf$"#,filename),.filename)
        return m
    }
}
