import PDFKit

struct PublicationReference {
    let text: String
    let destination: PDFDestination?
    let arxiv: String?
    let doi: String?
    let title: String
    let lines: [CGRect]

    init(_ raw: String, destination: PDFDestination? = nil, lines: [CGRect] = []) {
        self.lines = lines
        text = raw
        self.destination = destination
        func token(_ pattern: String) -> String? {
            raw.range(of: pattern, options: [.regularExpression,.caseInsensitive]).map { String(raw[$0]) }
        }
        arxiv = raw.lowercased().hasPrefix("doi:") ? nil : token(#"\b(?:\d{4}\.\d{4,5}|[a-z-]+(?:\.[a-z]+)?/\d{7})(?:v\d+)?\b"#)
            .flatMap { IdentifierKind.arxiv.value($0) }
        doi = token(#"\b10\.\d{4,9}/[^\s<>]+"#)?.trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
        let clean = raw.replacingOccurrences(of: #"^\[\d+\]\s*"#, with: "", options: .regularExpression)
        let pieces = clean.components(separatedBy: ". ")
        let authorEnd = pieces.indices.first { index in
            let last = pieces[index].split(separator: " ").last ?? ""
            return last.count > 1 && index + 1 < pieces.count
        }
        let candidate = authorEnd.map { pieces[$0+1] } ?? clean
        title = candidate.replacingOccurrences(of: #",?\s+(?:19|20)\d{2}[a-z]?\.?$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    }

    static func key(_ value: String) -> String {
        PaperSummary.fold(value).components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    @MainActor func local(in reader: Reader) -> [Paper] {
        let wanted = Self.key(title)
        var best = 0, found = [Paper]()
        for paper in reader.papers where paper.id != reader.current {
            guard let metadata = reader.summaries[paper.id] else { continue }
            let rank: Int
            if let arxiv, let id = metadata.arxivID, arxiv.lowercased() == id.lowercased() { rank = 4 }
            else if let doi, doi.lowercased() == metadata.doiID?.lowercased() { rank = 3 }
            else if let arxiv, let id = metadata.arxivID,
                    id.lowercased().replacingOccurrences(of: #"v\d+$"#, with:"",options:.regularExpression) ==
                    arxiv.lowercased().replacingOccurrences(of: #"v\d+$"#, with:"",options:.regularExpression) { rank = 2 }
            else if wanted.count >= 10, Self.key(paper.title) == wanted { rank = 1 }
            else { continue }
            if rank > best { best = rank; found.removeAll() }
            if rank == best { found.append(paper) }
        }
        return found
    }

    static func link(_ annotation: PDFAnnotation) -> PublicationReference? {
        if let url = annotation.url ?? (annotation.action as? PDFActionURL)?.url { return external(url) }
        guard let target = annotation.destination ?? (annotation.action as? PDFActionGoTo)?.destination else { return nil }
        return entry(at: target)
    }

    private static let webAddress = try! NSRegularExpression(pattern:#"https?://[^\s<>"。，“”【】]+"#,options:.caseInsensitive)

    static func textURL(on page:PDFPage,at point:CGPoint) -> (url:URL,rect:CGRect)? {
        guard let line = page.selectionForLine(at:point), line.numberOfTextRanges(on:page) > 0,
              let text = line.string as NSString?, text.contains("://") else { return nil }
        let start = line.range(at:0,on:page).location
        guard start != NSNotFound else { return nil }
        for match in webAddress.matches(in:text as String,range:NSRange(location:0,length:text.length)) {
            let range = NSRange(location:start+match.range.location,length:match.range.length)
            guard NSMaxRange(range) <= page.numberOfCharacters,
                  let selection = page.selection(for:range) else { continue }
            let rect = selection.bounds(for:page)
            guard rect.contains(point) else { continue }
            var value = text.substring(with:match.range)
            while let c = value.last, ".,;:!?]".contains(c) { value.removeLast() }
            if value.hasSuffix(")") && !value.contains("(") { value.removeLast() }
            if let url = URL(string:value), url.host != nil { return (url,rect) }
        }
        return nil
    }

    static func external(_ url:URL) -> PublicationReference? {
        let value = url.absoluteString
        if let id = ArxivQuery(text:value).identifier { return PublicationReference("arXiv:" + id) }
        if let doi = IdentifierKind.doi.value(value.components(separatedBy:CharacterSet(charactersIn:"?#")).first ?? value) { return PublicationReference("doi:" + doi) }
        return nil
    }

    static func entry(at target: PDFDestination) -> PublicationReference? {
        guard let page = target.page else { return nil }
        let point = target.point, bounds = page.bounds(for:.cropBox)
        guard bounds.contains(point) else { return nil }
        let area = CGRect(x:point.x-5, y:point.y-115, width:bounds.maxX-point.x+5, height:117)
        let lines = page.selection(for:area)?.selectionsByLine() ?? []
        var text = "", previous: CGRect?, boxes = [CGRect]()
        for line in lines {
            let box = line.bounds(for:page)
            guard box.midY <= point.y+1, box.minX >= point.x-10, box.minX < point.x+60,
                  let part = line.string?.trimmingCharacters(in:.whitespacesAndNewlines), !part.isEmpty else { continue }
            if let prior = previous {
                let gap = prior.midY-box.midY
                if gap < -3 { continue }
                if gap > max(13,prior.height*1.48) || part.range(of:#"^\[\d+\]"#,options:.regularExpression) != nil { break }
                if text.hasSuffix("-") { text.removeLast() } else { text += " " }
            } else if point.y-box.midY > 21 { return nil }
            boxes.append(box)
            text += part
            previous = box
        }
        let numbered = text.range(of:#"^\[\d{1,4}\]\s*\S"#,options:.regularExpression) != nil
        let year = text.range(of:#"\b(19|20)\d{2}[a-z]?\b"#, options:.regularExpression) != nil
        guard numbered || (year && text.contains(". ") && text.range(of:#"^\p{L}"#,options:.regularExpression) != nil) else { return nil }
        return PublicationReference(text,destination:target,lines:boxes)
    }

    // Recognize numbered entries even when the reader scrolls directly to the bibliography.
    static func bibliography(on page:PDFPage, at point:CGPoint) -> PublicationReference? {
        guard let line = page.selectionForLine(at:point), line.bounds(for:page).contains(point) else { return nil }
        let box = line.bounds(for:page)
        let area = CGRect(x:box.minX-55,y:box.minY-1,width:box.width+60,height:115)
        let lines = page.selection(for:area)?.selectionsByLine() ?? []
        for candidate in lines.reversed() {
            let rect = candidate.bounds(for:page)
            guard rect.midY >= box.minY,
                  candidate.string?.range(of:#"^\s*\[\d{1,4}\]\s+"#,options:.regularExpression) != nil else { continue }
            let target = PDFDestination(page:page,at:CGPoint(x:rect.minX,y:rect.maxY+2))
            guard let item = entry(at:target), item.lines.contains(where:{$0.contains(point)}),
                  item.text.range(of:#"\b(?:19|20)\d{2}\b"#,options:.regularExpression) != nil,
                  item.lookup != nil else { return nil }
            return item
        }
        return nil
    }

    // Plain numeric references lack a PDF link. Search only after a click on a bracketed number.
    static func plain(on page: PDFPage, point: CGPoint) -> PublicationReference? {
        guard let doc = page.document, let selection = page.selectionForLine(at:point),
              selection.numberOfTextRanges(on:page) > 0, let line = selection.string as NSString?, line.contains("["),
              let expression = try? NSRegularExpression(pattern:#"\[\d{1,4}\]"#) else { return nil }
        for result in expression.matches(in:line as String,range:NSRange(location:0,length:line.length)) {
            let start = selection.range(at:0,on:page).location
            guard start != NSNotFound, start+NSMaxRange(result.range) <= page.numberOfCharacters,
                  let mark = page.selection(for:NSRange(location:start+result.range.location,length:result.range.length)),
                  mark.bounds(for:page).contains(point) else { continue }
            let label = line.substring(with:result.range)
            for index in (max(0,doc.pageCount-24)..<doc.pageCount).reversed() {
                guard let candidate = doc.page(at:index), let source = candidate.string as NSString? else { continue }
                let range = source.range(of:"\n"+label+" ", options:.backwards)
                guard range.location != NSNotFound, range.location+1 < candidate.numberOfCharacters else { continue }
                guard let rect = candidate.selection(for:NSRange(location:range.location+1,length:label.utf16.count))?.bounds(for:candidate), !rect.isEmpty else { continue }
                let target = PDFDestination(page:candidate,at:CGPoint(x:rect.minX,y:rect.maxY+2))
                if let item = entry(at:target), item.text.hasPrefix(label+" "),
                   item.text.range(of:#"\b(19|20)\d{2}\b"#,options:.regularExpression) != nil { return item }
            }
        }
        return nil
    }
}
