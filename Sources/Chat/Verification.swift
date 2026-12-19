import Foundation

enum ClaimCheck {
    static func normalized(_ text:String)->String {
        var s=text.replacingOccurrences(of:"\u{F0A0}",with:" ").replacingOccurrences(of:#"(?<=10)(?=[⁻⁺⁰¹²³⁴⁵⁶⁷⁸⁹])"#,with:"^",options:.regularExpression).precomposedStringWithCompatibilityMapping
        for (from,to) in [("−","-"),("∣","|"),("\\mid","|"),("\\pi","π"),("\\theta","θ"),("\\beta","β"),("\\lambda","λ"),("\\times","×"),(" %","%"),("\\%","%"),("–","-")] {
            s=s.replacingOccurrences(of:from,with:to)
        }
        // Alternate renderings of angular units, LaTeX operators and solar symbols.
        s=s.replacingOccurrences(of:"\\pm",with:"±")
            .replacingOccurrences(of:"微角秒",with:" μas")
            .replacingOccurrences(of:"微弧秒",with:" μas")
            .replacingOccurrences(of:#"\\mu\s*(?:\\mathrm\{as\}|as)"#,with:"μas",options:.regularExpression)
            .replacingOccurrences(of:#"(?<=\d)\s*M\s*_\s*\{?\\odot\}?"#,with:" solar masses ",options:.regularExpression)
        // Bind the shared trailing unit before normalizing scientific notation.
        s=s.replacingOccurrences(of:#"(?<=\d)\s*(?i:and|和|与|、)\s*([+-]?\d+(?:\.\d+)?)\s*([kMG]?Hz|[MG]pc|[kMGT]?eV|km/s)(?![A-Za-z])"#,with:" $2 and $1 $2",options:.regularExpression)
            .replacingOccurrences(of:#"\(\s*(\d+(?:\.\d+)?)\s*±\s*(\d+(?:\.\d+)?)\s*\)\s*[×⨯]\s*10\s*\^?\s*\{?([+-]?\d+)\}?"#,with:"$1e$3 ± $2e$3",options:.regularExpression)
        // Keep range endpoints positive without erasing a genuine negative sign.
        s=s.replacingOccurrences(of:#"(?<![\d.+-])(\d+(?:\.\d+)?)\s*-\s*(?=\d+(?:\.\d+)?\s*(?:Hz|kHz|MHz|Mpc|Gpc|km/s)\b)"#,with:"$1 to ",options:.regularExpression)
        return s.replacingOccurrences(of:#"(?<=\d)þ(?=\s*\d+(?:\.\d+)?\s*-\s*\d)"#,with:"+",options:.regularExpression)
            .replacingOccurrences(of:#"(?<=\d)\s*(?:M\s*⊙|M\s*☉|M\s*\\odot)"#,with:" solar masses ",options:.regularExpression)
            .replacingOccurrences(of:#"(?<![\d.×⨯ ])10\s*\^\s*\{?([+-]?\d+)\}?"#,with:"1e$1",options:.regularExpression)
            .replacingOccurrences(of:#"(?<=\d),(?=\d{3}(?!\d))"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"(\d(?:\.\d+)?)\s*[×⨯]\s*10\s*\^?\s*\{?([+-]?\d+)\}?"#,with:"$1e$2",options:.regularExpression)
            .replacingOccurrences(of:#"(?<=\d)\s+([kKmMbB])(?![a-zA-Z])"#,with:"$1",options:.regularExpression)
    }
    static func numbers(_ s:String)->Set<String> {
        var result=Set<String>()
        let source=s.replacingOccurrences(of:#"(?<=[a-df-zA-DF-Z])-([0-9])"#,with:"$1",options:.regularExpression)
        for m in source.matches(of:#/([+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)([kKmMbB%](?![A-Za-z])|)/#) {
            guard let value=Decimal(string:String(m.1),locale:Locale(identifier:"en_US_POSIX")) else {continue}
            result.insert("\(value)"+m.2.lowercased())
        }
        return result
    }
    static func issues(_ body:String,_ evidence:String)->[String] {
        let claim=normalized(body.replacingOccurrences(of:#"^\s*(?:#+\s*)?\d+[.、)]\s+"#,with:"",options:.regularExpression))
        let proof=normalized(evidence)
        var supported=numbers(proof)
        // Expand count suffixes only in count contexts, never for lengths or SI units.
        for match in proof.matches(of:#/(\d+(?:\.\d+)?)([KkMB])\s*(?:tokens?|parameters?|samples?|examples?|个|条|张|参数|样本)/#) {
            guard let value=Decimal(string:String(match.1),locale:Locale(identifier:"en_US_POSIX")) else {continue}
            let scale:Decimal=match.2=="B" ? 1_000_000_000 : match.2=="M" ? 1_000_000 : 1000
            supported.insert(String(describing:value*scale))
        }
        let missing=numbers(claim).subtracting(supported)
        let symbols=FactAudit.symbols(claim).subtracting(FactAudit.symbols(proof))
        let units = measurements(claim).subtracting(measurements(proof))
        return missing.sorted()+symbols.sorted()+units.sorted()
    }

    // Bind units to their own value, even when the same numbers occur in another column.
    static func measurements(_ text:String)->Set<String> {
        let canonical=text.replacingOccurrences(of:"太阳质量",with:" solar masses")
            .replacingOccurrences(of:"兆秒差距",with:" Mpc")
            .replacingOccurrences(of:"千赫兹",with:"kHz")
            .replacingOccurrences(of:"赫兹",with:"Hz")
        // A central estimate and its unit can be separated by the reported uncertainty.
        let estimates=canonical
            .replacingOccurrences(of:#"(?<=\d)\s*±\s*\d+(?:\.\d+)?[eE][+-]?\d+\s+"#,with:" ",options:.regularExpression)
            .replacingOccurrences(of:#"(?<=\d)\s*\(\s*[±+]\s*\d+(?:\.\d+)?(?:\s*-\s*\d+(?:\.\d+)?)?\s*\)\s*(?=μas|solar mass|[kMG]?Hz|[kMGT]?eV|[MG]pc|km/s)"#,with:" ",options:.regularExpression)
            .replacingOccurrences(
            of:#"(?<=\d)\s*(?:±\s*\d+(?:\.\d+)?|\+\s*\d+(?:\.\d+)?\s*-\s*\d+(?:\.\d+)?)\s*(?=μas|solar mass|[kMG]?Hz|[kMGT]?eV|[MG]pc|km/s)"#,
            with:" ",options:.regularExpression)
        var pairs=Set<String>()
        for m in estimates.matches(of:#/([+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\s*(μas|solar mass(?:es)?|[kMG]?Hz|[kMGT]?eV|Mpc|Gpc|km\/s)(?![A-Za-z])/#) {
            if let number=numbers(String(m.1)).first { pairs.insert(number+" "+String(m.2)) }
        }
        return pairs
    }
}

enum QuoteAnchor {
    static func extract(_ quote:String,from body:String)->String? {
        let key=FactSheet.key(quote)
        guard key.count>=8 else {return nil}
        if let r=body.range(of:quote) {return String(body[r])}
        let words=body.split(whereSeparator:\.isWhitespace)
        for i in words.indices {
            var joined=""
            for j in i..<min(words.count,i+36) {
                joined+=words[j]
                if joined.count>=key.count && FactSheet.key(joined).contains(key) {return words[i...j].joined(separator:" ")}
                if joined.count>key.count+14 {break}
            }
        }
        return nil
    }
    // Preserve the original characters and whitespace for PDF text selection.
    static func anchored(_ source:SourceLink,claim:String)->SourceLink {
        guard source.web==nil, source.excerpt.count>145 else {return source}
        let body=claim.replacingOccurrences(of:#"\[\d+\]"#,with:"",options:.regularExpression)
        let numbers=ClaimCheck.numbers(ClaimCheck.normalized(body))
        let terms=Set(KnowledgeIndex.terms(body).filter{$0.count>2})
        let text=source.excerpt
        var best="", score = -1
        var start=text.startIndex
        while start<text.endIndex {
            let window=text[start...].prefix(145)
            let end=window.endIndex==text.endIndex ? window.endIndex :
                (window.dropFirst(96).lastIndex(where:\.isWhitespace) ?? window.endIndex)
            let slice=String(text[start..<end]).trimmingCharacters(in:.whitespacesAndNewlines)
            if slice.count>=48 {
                let hits=numbers.intersection(ClaimCheck.numbers(ClaimCheck.normalized(slice))).count
                let value=hits*8+terms.intersection(KnowledgeIndex.terms(slice)).count
                if value>score {score=value;best=slice}
            }
            if window.endIndex==text.endIndex {break}
            let next=window.dropFirst(48)
            start=next.firstIndex(where:\.isWhitespace) ?? next.startIndex
        }
        var result=source
        if !best.isEmpty {result.anchor=best}
        return result
    }

    static func focus(_ source:SourceLink,claim:String,quote:String?=nil)->SourceLink {
        guard source.web==nil else {return source}
        let body=claim.replacingOccurrences(of:#"\[\d+\]"#,with:"",options:.regularExpression)
        let wanted=ClaimCheck.numbers(ClaimCheck.normalized(body))
            .intersection(ClaimCheck.numbers(ClaimCheck.normalized(source.excerpt)))
        let anchor=quote.flatMap{extract($0,from:source.excerpt)}
        if let anchor,anchor.count<=520,(!wanted.isEmpty || anchor.count>=min(60,source.excerpt.count)),wanted.isSubset(of:ClaimCheck.numbers(ClaimCheck.normalized(anchor))) {
            var ref=source
            ref.excerpt=anchor
            return ref
        }
        guard source.excerpt.count>180 else {return source}
        let words=Set(KnowledgeIndex.terms(body).filter{$0.count>2})
        let sentences=source.excerpt.replacingOccurrences(of:#"(?<=[.!?。！？])\s+(?=[A-Z\u4e00-\u9fff])"#,with:"\n\n",options:.regularExpression)
        var best=0,chosen=""
        for sentence in sentences.components(separatedBy:"\n\n") {
            let lines=sentence.components(separatedBy:.newlines)
            for i in lines.indices {
                let candidate=lines[i..<min(lines.count,i+5)].joined(separator:"\n").trimmingCharacters(in:.whitespaces)
                guard candidate.count>=32 else {continue}
                let hits=words.intersection(KnowledgeIndex.terms(candidate)).count
                let values=wanted.intersection(ClaimCheck.numbers(ClaimCheck.normalized(candidate))).count
                let score=hits+values*5+(anchor.map{candidate.contains($0)}==true ? 2:0)
                if score>best {best=score;chosen=candidate}
            }
        }
        guard best>0,wanted.isSubset(of:ClaimCheck.numbers(ClaimCheck.normalized(chosen))) else {return source}
        var ref=source
        ref.excerpt=chosen
        return ref
    }

}

extension ChatEngine {
    static func hint(_ question:String)->String {
        let patterns=[("学习率|优化器|超参|并行","training details optimizer learning rate batch parallelism"),("对照|基线","baseline training settings appendix"),("参考分布|参考策略|损失","reference distribution constraint objective"),("训练.*模型","base models training setup")]
        return patterns.filter{question.range(of:$0.0,options:.regularExpression) != nil}.map{$0.1}.joined(separator:" ")
    }
}
