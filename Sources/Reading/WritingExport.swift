import Foundation

enum BibTeXExport {
    // Keep the key independent of edits, sorting and the selected subset.
    static func entry(_ paper: Paper, metadata m: PaperMetadata?) -> String {
        let special: [Character:String] = ["\\":"\\textbackslash{}", "^":"\\textasciicircum{}", "~":"\\textasciitilde{}"]
        func escape(_ value: String) -> String {
            let line = value.split(whereSeparator:\.isNewline).joined(separator:" ")
            return line.map { special[$0] ?? ("{}%&#$_".contains($0) ? "\\" + String($0) : String($0)) }.joined()
        }
        let key = "yu" + paper.id.prefix(16)
        var fields = ["title = {{\(escape(m?.title?.text ?? paper.title))}}"]
        func add(_ name: String, _ value: String?) {
            if let value, !value.isEmpty { fields.append(name + " = {" + escape(value) + "}") }
        }
        if let raw = m?.authors?.text {
            let explicit = raw.range(of:#"[;；、]|\s+and\s+"#, options:[.regularExpression,.caseInsensitive]) != nil
            let names = raw.replacingOccurrences(of:#"\s+and\s+"#,with:";",options:[.regularExpression,.caseInsensitive])
                .components(separatedBy:CharacterSet(charactersIn:explicit ? ";；、" : ",，"))
                .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
            add("author",names.joined(separator:" and "))
        }
        add("year",m?.year?.text)
        var type = "misc"
        if let venue = m?.venue?.text {
            if venue.range(of:#"(?i)\b(conference|proceedings|symposium|workshop|ICML|NeurIPS|ICLR|AAAI|ACL|CVPR|ECCV|ICCV)\b|会议|大会"#,options:.regularExpression) != nil {
                type = "inproceedings"
                add("booktitle",venue)
            } else if venue.range(of:#"(?i)\b(journal|transactions|nature|science)\b|学报|期刊"#,options:.regularExpression) != nil {
                type = "article"
                add("journal",venue)
            } else { add("howpublished",venue) }
        }
        if let doi = m?.doi?.text { add("doi",IdentifierKind.doi.value(doi) ?? doi) }
        if let arxiv = m?.arxiv?.text ?? m?.downloadedID {
            add("archivePrefix","arXiv")
            add("eprint",IdentifierKind.arxiv.value(arxiv) ?? arxiv)
        }
        return "@\(type){\(key),\n  " + fields.joined(separator:",\n  ") + "\n}"
    }
}

enum ReadingMarkdown {
    // Treat imported text as data, including HTML, links and image syntax.
    static func literal(_ value: String) -> String {
        value.map { c in
            if c == "&" { return "&amp;" }
            if c == "<" { return "&lt;" }
            if c == ">" { return "&gt;" }
            if c.isNewline { return "\n" }
            return "\\*_[]~|#".contains(c) || c.asciiValue == 96 ? "\\" + String(c) : String(c)
        }.joined()
    }

    static func annotations(_ marks: [LibraryMark], papers: [Paper]) -> String {
        let groups = Dictionary(grouping:marks,by:{ $0.id.paper })
        let titles = Dictionary(uniqueKeysWithValues:papers.map { ($0.id,$0.title) })
        var seen = Set<String>()
        return marks.map(\.id.paper).filter { seen.insert($0).inserted }.map { id in
            var blocks = ["# " + literal(titles[id] ?? id)]
            for mark in groups[id] ?? [] {
                let e = mark.row.entry
                let side = mark.archived ? "旧译文" : (mark.id.translated ? "中文译文" : "原文")
                let pages = Set(e.lines.map { $0.page+1 }).sorted().map(String.init).joined(separator:"、")
                blocks.append("## \(side) · 第 \(pages) 页 · \(e.color.name)")
                blocks.append("> " + literal(e.text).replacingOccurrences(of:"\n",with:"\n> "))
                if let note = e.note, !note.isEmpty { blocks.append("**备注**\n\n" + literal(note)) }
            }
            return blocks.joined(separator:"\n\n")
        }.joined(separator:"\n\n---\n\n")
    }

    static func article(_ notes: [Note], paper: Paper, metadata: PaperMetadata?) -> String {
        var blocks = ["# " + literal(paper.title)]
        let info = [metadata?.authors?.text,metadata?.year?.text].compactMap{$0}.joined(separator:" · ")
        if !info.isEmpty { blocks.append(literal(info)) }
        func add(_ value: String?) {
            if let value, !value.isEmpty { blocks.append(literal(value)) }
        }
        func table(_ rows: [[String]]?) {
            guard let rows, let width = rows.map(\.count).max(), width > 0 else {return}
            var lines = rows.map { row in
                "| " + (0..<width).map { i in
                    i < row.count ? literal(row[i]).replacingOccurrences(of:"\n",with:"<br>") : ""
                }.joined(separator:" | ") + " |"
            }
            lines.insert("|" + String(repeating:" --- |",count:width),at:1)
            blocks.append(lines.joined(separator:"\n"))
        }
        let label = notes.first?.isQuick == true ? "速读" : "精读"
        blocks.append("**\(label)**")
        add(notes.first?.title)
        add(notes.first?.overview)
        for note in notes {
            blocks.append("## " + literal(note.chapter))
            for p in note.passages {
                for paragraph in p.explanation.split(whereSeparator:\.isNewline) { add(String(paragraph)) }
                for cue in (p.highlights ?? []) + (p.diagram?.items ?? []) { add(cue.label + " · " + cue.detail) }
                if let demo = p.demo {
                    add(demo.prompt)
                    add(demo.full)
                    for item in demo.items { add("\(item.label) · \(item.without) · \(item.reason)") }
                }
                if let refs=p.anchors,let chain=p.lessonRefs {
                    for i in chain where refs.indices.contains(i) {
                        guard let quote=refs[i].quote,!quote.isEmpty else {continue}
                        blocks.append("> 原文第 \(refs[i].page+1) 页 · " + literal(quote).replacingOccurrences(of:"\n",with:"\n> "))
                    }
                }
                add(p.caption)
                table(p.table)
                var seen = Set<String>()
                for image in (p.illustrations ?? []) + (p.originals ?? []) where seen.insert(image.key).inserted {
                    add("\(image.label) · 原文第 \(image.page+1) 页　\(image.read)")
                    table(image.rows)
                }
                for entry in p.factRows ?? [] { add(entry.fact.line) }
                for warning in p.cautions ?? [] { add("注意 · " + warning) }
                if let values = p.unchecked, !values.isEmpty { add("请核对原表 · " + values.joined(separator:"、")) }
                let pages = Set((p.anchors ?? []).map { $0.page+1 }).sorted()
                if !pages.isEmpty { blocks.append("原文第 " + pages.map(String.init).joined(separator:"、") + " 页") }
            }
        }
        return blocks.joined(separator:"\n\n")
    }
}

struct WritingExport {
    enum Content {
        case references([Paper])
        case annotations([LibraryMark], [Paper])
        case article(Paper, [Note])
    }
    let content: Content
    let title: String
    var bib: Bool { if case .references = content {return true}; return false }
    var ext: String { bib ? "bib" : "md" }
    var suffix = ""
    var filename: String { Self.filename(title, ext:ext, suffix:suffix) }
    static func filename(_ title: String, ext: String, suffix: String = "") -> String {
        var name = title.components(separatedBy:CharacterSet(charactersIn:"/:").union(.controlCharacters)).joined(separator:"-")
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"."))
        name = name.trimmingCharacters(in:edges)
        let budget = max(0,220 - suffix.utf8.count)
        var stem = ""
        for character in name {
            guard stem.utf8.count + character.utf8.count <= budget else {break}
            stem.append(character)
        }
        stem = stem.trimmingCharacters(in:edges)
        return (stem.isEmpty ? "YuReader" : stem) + suffix + "." + ext
    }

    func render() throws -> String {
        let text: String
        switch content {
        case .references(let papers):
            text = try papers.map { try BibTeXExport.entry($0,metadata:MetadataStore.load($0)) }.joined(separator:"\n\n")
        case .annotations(let marks,let papers):
            text = ReadingMarkdown.annotations(marks,papers:papers)
        case .article(let paper,let notes):
            guard !notes.isEmpty else { throw ReaderError("没有可导出的解读。") }
            text = try ReadingMarkdown.article(notes,paper:paper,metadata:MetadataStore.load(paper))
        }
        guard !text.isEmpty else {throw ReaderError("没有可导出的内容。")}
        return text + "\n"
    }
}
