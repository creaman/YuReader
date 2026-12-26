import Foundation

enum EvidenceAudit {
    static func clean(_ s:String)->String {
        s.lowercased().filter{$0.isLetter || $0.isNumber}
    }

    // Use the whole quote first. A shortened excerpt must occur on just one page.
    static func resolve(_ quote:String,preferred:[Int],texts:[String])->(Int,String)? {
        let key=clean(quote)
        guard key.count>=5 else { return nil }
        let matches=texts.indices.filter{texts[$0].contains(key)}
        if let p=preferred.first(where:{matches.contains($0-1)}) { return (p,quote) }
        if matches.count==1,key.count>=12 { return (matches[0]+1,quote) }
        guard matches.isEmpty else { return nil }
        let words=quote.split(whereSeparator:{$0.isWhitespace}).prefix(90)
        guard words.count>=6 else { return nil }
        for n in [16,12,8,6] where words.count>=n {
            var found=[Int:String]()
            for i in 0...(words.count-n) {
                let fragment=words[i..<(i+n)].joined(separator:" ")
                let part=clean(fragment)
                guard part.count>=28 else { continue }
                let pages=texts.indices.filter{texts[$0].contains(part)}
                if pages.count==1,found[pages[0]]==nil {found[pages[0]]=fragment}
            }
            if found.count==1,let hit=found.first {return (hit.key+1,hit.value)}
            if found.count>1 { return nil }
        }
        return nil
    }

    static func columns(_ names:[String],header:[String],selected:[[String]] = [])->[Int] {
        var ids=[Int]()
        func normalized(_ s:String)->String {
            s.lowercased().filter{ !$0.isWhitespace }.trimmingCharacters(in:CharacterSet(charactersIn:"."))
        }
        for name in names {
            let key=normalized(name)
            var found=header.indices.filter {normalized(header[$0])==key}
            // Some tables specify a metric by its row category and column together.
            if found.isEmpty,let row=selected.first,selected.allSatisfy({$0.count==header.count}) {
                let categories=header.indices.filter { k in
                    TableReview.number(row[k])==nil && !normalized(row[k]).isEmpty &&
                    selected.allSatisfy{normalized($0[k])==normalized(row[k])}
                }
                found=header.indices.filter { j in
                    categories.contains{ k in k != j && normalized(row[k])+"/"+normalized(header[j])==key }
                }
            }
            guard !key.isEmpty,found.count==1,let j=found.first,j>0 else { return [] }
            if !ids.contains(j) {ids.append(j)}
        }
        return ids
    }

    static func signed(_ n:Double)->String {
        String(format:"%+.4f",locale:Locale(identifier:"en_US_POSIX"),n)
            .replacingOccurrences(of:#"\.?0+$"#,with:"",options:.regularExpression)
    }

    // Rows representing different tasks or metrics have no shared baseline.
    static func comparableRows(_ header:[String]) -> Bool {
        guard let axis = header.first else {return false}
        return axis.range(of:#"(?i)data\s*set|benchmark|\b(tasks?|metrics?|corpus|corpora|domains?|languages?|splits?)\b|数据集|任务|基准|指标|语料|领域|语言"#,options:.regularExpression) == nil
    }

    // Only compare two values within the same column and table, preserving the row conditions.
    static func differences(_ rows:[[String]],ids:[Int],columns:[Int])->[String] {
        guard let h=rows.first,comparableRows(h),let first=ids.first,first>0,rows.indices.contains(first),
              rows[first].count==h.count else { return [] }
        var lines=[String]()
        for j in columns where j>0 && h.indices.contains(j) {
            guard let base=TableReview.number(rows[first][j]) else {continue}
            var values=[String]()
            for r in ids.dropFirst() where r>0 && rows.indices.contains(r) && rows[r].count==h.count {
                guard let v=TableReview.number(rows[r][j]),(v-base).isFinite,
                      rows[r][j].contains("%")==rows[first][j].contains("%") else {continue}
                values.append("r\(r) \(signed(v-base))"+(rows[r][j].contains("%") ? " 个百分点":""))
            }
            if !values.isEmpty {lines.append("\(h[j]) 相对 r\(first) 的差值为 "+values.joined(separator:"、"))}
        }
        return lines
    }

    static func comparisonFacts(_ tables:[Illustration],body:String)->String {
        var facts=[String]()
        let decimal=try? NSRegularExpression(pattern:#"(?<![\d.])\d+\.\d+(?!\d)"#)
        let numbers=Set((decimal?.matches(in:body,range:NSRange(body.startIndex...,in:body)) ?? []).map{(body as NSString).substring(with:$0.range)})
        for table in tables {
            guard let rows=table.rows,let h=rows.first else {continue}
            for j in h.indices.dropFirst() {
                let ids=rows.indices.filter { r in
                    guard r>0,rows[r].count==h.count else {return false}
                    let value=rows[r][j].trimmingCharacters(in:CharacterSet(charactersIn:"♭*% "))
                    return numbers.contains(value) && TableReview.number(value) != nil
                }
                guard ids.count>1 else {continue}
                let lines=differences(rows,ids:Array(ids.prefix(10)),columns:[j])
                facts+=lines.map{table.key+" "+$0}
            }
        }
        return String(facts.joined(separator:"\n").prefix(2400))
    }

    // Correct simple explicit inequalities only. Avoid interpreting model sizes and units as scores.
    static func direction(_ text:String)->String {
        let pattern = #"(?<![\d.\-−])(\d+\.\d+)\s*(略高于|略低于|高于|低于|等于)\s*(\d+\.\d+)(?![\d.%％a-zA-Z])"#
        guard let re=try? NSRegularExpression(pattern:pattern) else {return text}
        var out=text
        for m in re.matches(in:text,range:NSRange(text.startIndex...,in:text)).reversed() {
            let source=text as NSString
            guard let a=Double(source.substring(with:m.range(at:1))),let b=Double(source.substring(with:m.range(at:3))),
                  let r=Range(m.range(at:2),in:out) else {continue}
            let op=a==b ? "等于":(a>b ? "高于":"低于")
            if !out[r].hasSuffix(op) {out.replaceSubrange(r,with:op)}
        }
        return out
    }

    static func bind(_ article:StudyArticle,pages:[ParsedPage],assets:[Illustration])->StudyArticle {
        var result=article
        let texts=pages.map{clean($0.text)}
        for i in result.sections.indices {
            var s=result.sections[i]
            s.paras=s.paras.map(direction)
            if let q=s.quote,let (page,actual)=resolve(q,preferred:s.pages,texts:texts) {
                s.pages=[page]+s.pages.filter{$0 != page}
                s.quote=actual
            }
            if let a=assets.first(where:{$0.key==s.asset}),let rows=a.rows,let h=rows.first {
                let selected=(s.rows ?? []).compactMap{ $0>0 && rows.indices.contains($0) ? rows[$0]:nil }
                s.cols=columns(s.metrics ?? [],header:h,selected:selected)
                if !s.pages.contains(a.page+1) {s.pages.append(a.page+1)}
            }
            result.sections[i]=s
        }
        return result
    }
}
