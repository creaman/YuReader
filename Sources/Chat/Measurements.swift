import Foundation

/// A source-local measurement. The original excerpt remains the citation authority.
struct MeasurementFact {
    let parameter, value, upper, lower, unit, original: String
    let source: Int

    private static let pattern = try! NSRegularExpression(pattern:
        #"(?<![\d.])(?:\(\s*(?=\d+(?:\.\d+)?\s*±))?([+\-−]?\d+(?:\.\d+)?(?:[Ee][+\-−]?\d+)?)(?:\s*[\(\{]?\s*(?:[þ+]\s*(\d+(?:\.\d+)?)\s*[\-−]\s*(\d+(?:\.\d+)?)|±\s*(\d+(?:\.\d+)?))\s*[\)\}]?)?\s*(?:[×⨯]\s*10\s*\^?\s*\{?[+-]?\d+\}?\s*)?(μas|Me\b|微角秒|微弧秒|M\s*[⊙☉]|solar masses|太阳质量|兆秒差距|千赫兹|赫兹|(?:[kMG]?Hz|[MG]pc|[kMGT]?eV|km/s)(?![A-Za-z])|%)?"#)

    static func extract(_ text:String,source:Int)->[Self] {
        let text=text.replacingOccurrences(of:"\u{F0A0}",with:" ")
        let ns=text as NSString
        return pattern.matches(in:text,range:NSRange(location:0,length:ns.length)).compactMap { m in
            func field(_ i:Int)->String {
                let range=m.range(at:i)
                return range.location==NSNotFound ? "":ns.substring(with:range)
            }
            guard !field(2).isEmpty || !field(4).isEmpty || !field(5).isEmpty else {return nil}
            let start=max(0,m.range.location-60)
            let context=ns.substring(with:NSRange(location:start,length:m.range.location-start))
            let parameter=context.split(whereSeparator:{".。;；,\n".contains($0)}).last.map(String.init) ?? ""
            let symmetric=field(4)
            return Self(parameter:parameter.trimmingCharacters(in:.whitespaces),value:field(1),
                        upper:symmetric.isEmpty ? field(2):symmetric,lower:symmetric.isEmpty ? field(3):symmetric,
                        unit:field(5),original:field(0),source:source)
        }
    }

    var expression:String {
        original.trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
            .replacingOccurrences(of:#"([×⨯])\s*10([0-9])\b"#,with:"$1 10^$2",options:.regularExpression)
    }

    static func expand(_ draft:String,links:[SourceLink])->String {
        guard draft.contains("⟦") else {return draft}
        var parts=draft.components(separatedBy:"<<<")
        parts[0]=parts[0].components(separatedBy:.newlines).map { line in
            var output=line
            for marker in line.matches(of:#/⟦(\d+)\.(\d+)⟧/#) {
                guard let id=Int(marker.1),let index=Int(marker.2),id>0,id<=links.count,
                      line.contains("[\(id)]") else {continue}
                let facts=extract(links[id-1].excerpt,source:id)
                guard index>0,index<=facts.count else {continue}
                output=output.replacingOccurrences(of:String(marker.0),with:facts[index-1].expression)
            }
            return output
        }.joined(separator:"\n")
        return parts.joined(separator:"<<<")
    }

    static func hints(_ links:[SourceLink],ids:[Int])->String {
        var lines=[String]()
        for id in ids where links.indices.contains(id-1) {
            for (index,fact) in extract(links[id-1].excerpt,source:id).enumerated() where !fact.upper.isEmpty {
                lines.append("⟦\(id).\(index+1)⟧ [\(fact.source)] \(fact.parameter.suffix(50)) | \(fact.expression)")
                if lines.count==8 {break}
            }
            if lines.count==8 {break}
        }
        return lines.isEmpty ? "":"\n原文完整测量式。所问包含误差、不确定度或量级时，直接用对应占位符代替完整数值与单位，同行必须附原编号，如 数值为⟦1.1⟧ [1]。程序自动填充。只问中心值时照录所问值。定位引文仍逐字摘录。\n"+lines.joined(separator:"\n")
    }
}
