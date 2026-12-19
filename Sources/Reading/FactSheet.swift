import Foundation

struct PaperFact: Codable, Equatable {
    let category:String
    let subject:String
    let condition:String
    let value:String
    let page:Int
    let quote:String

    var line:String { "P\(page) \(category) · \(subject) · \(condition) · \(value)" }
}

struct FactSheet: Codable, Equatable {
    var facts:[PaperFact] = []
    var summary:String { facts.map(\.line).joined(separator:"\n") }

    // Preserve signs, variable case, decimal points and the order of the operands.
    static func key(_ text:String)->String {
        text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of:#"-\s*\n\s*(?=[a-z])"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:"∣",with:"|").replacingOccurrences(of:"−",with:"-")
            .filter{ !$0.isWhitespace && $0 != "\u{ad}" }
    }

    func grounded(in pages:[ParsedPage])->Self {
        let normalized=pages.map{Self.key($0.text)}
        var seen=Set<String>(),accepted=[PaperFact]()
        for f in facts.prefix(32) {
            let q=Self.key(f.quote)
            guard (12...480).contains(q.count),!f.subject.isEmpty,!f.value.isEmpty,
                  f.category.count<=24,f.subject.count<=80,f.condition.count<=120,f.value.count<=180 else {continue}
            let page:Int
            if normalized.indices.contains(f.page-1),normalized[f.page-1].contains(q) {
                page=f.page
            } else {
                let hits=normalized.indices.filter{normalized[$0].contains(q)}
                guard hits.count==1,let hit=hits.first else {continue}
                page=hit+1
            }
            let claim=f.condition+" "+f.value
            guard FactAudit.quantities(claim).isSubset(of:FactAudit.quantities(f.quote)),
                  FactAudit.symbols(claim).isSubset(of:FactAudit.symbols(f.quote)),
                  FactAudit.supportsScope(claim,proof:f.quote),
                  seen.insert([f.subject,f.condition,f.value].joined(separator:"\n")).inserted else {continue}
            accepted.append(PaperFact(category:f.category,subject:f.subject,condition:f.condition,value:f.value,page:page,quote:f.quote))
        }
        return Self(facts:accepted)
    }

    // Align explicitly parallel lists only. Never infer a missing count or sort the values.
    static func sampleGroups(_ pages:[ParsedPage])->[PaperFact] {
        let amount = #"\d+(?:\.\d+)?[KMB]?"#
        let list = amount + #"(?:\s*,\s+(?:and\s+)?"# + amount + #")*"#
        let pattern = #"(?i)(?<![\d.,])\b("# + list + #")\s+(?:multi-turn\s+)?(?:instruction-response\s+)?(?:samples|examples|pairs)\s+of\s+("# + list + #")\s+tokens\s+for\s+([a-z][a-z0-9._-]*[a-z0-9])\b"#
        guard let re=try? NSRegularExpression(pattern:pattern),let num=try? NSRegularExpression(pattern:"(?i)"+amount) else {return []}
        var out=[PaperFact]()
        for (i,page) in pages.enumerated() {
            let s=page.text.replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression) as NSString
            for match in re.matches(in:s as String,range:NSRange(location:0,length:s.length)) {
                func values(_ n:Int)->[String] {
                    num.matches(in:s as String,range:match.range(at:n)).map{s.substring(with:$0.range)}
                }
                let counts=values(1),lengths=values(2)
                guard counts.count==lengths.count,counts.count<=8,Set(lengths).count==lengths.count else {continue}
                let model=s.substring(with:match.range(at:3))
                guard model.rangeOfCharacter(from:.decimalDigits) != nil || model.contains("-") else {continue}
                let mapping=zip(lengths,counts).map{"\($0) 词元对应 \($1) 条"}.joined(separator:"，")
                out.append(.init(category:"数据规模",subject:model,condition:"序列长度与样本量",value:mapping,page:i+1,quote:s.substring(with:match.range)))
                if out.count>=8 {return out}
            }
        }
        return out
    }


    struct Claim:Codable {
        let category:String
        let subject:String
        let condition:String
        let value:String
        let source:Int
    }
    struct Draft:Codable { let facts:[Claim] }

    static func resolve(_ claims:[Claim],sources:[FactAudit.Source],pages:[ParsedPage])->Self {
        let mapped=claims.compactMap{ c -> PaperFact? in
            guard sources.indices.contains(c.source-1) else {return nil}
            let src=sources[c.source-1]
            return PaperFact(category:c.category,subject:c.subject,condition:c.condition,value:c.value,page:src.page,quote:src.text)
        }
        return Self(facts:mapped).grounded(in:pages)
    }

    // Assign the page and extract directly from the PDF text. The model returns only the source ID.
    static func excerpts(_ pages:[ParsedPage])->[FactAudit.Source] {
        let patterns=[
            #"(?i)collect(?:ed)?\s+\d|(?:samples?|examples?|pairs?) of \d|训练样本|样本量|共计"#,
            #"(?i)margin β|weighting factor|final (?:training )?objective|[λβ]\s*[⋅·]|超参数|总损失"#,
            #"(?i)we exclude|evaluation length|sequence lengths \(|评测长度|排除"#,
            #"(?i)sequence parallel|\d×[HA]\d{3}|throughput|吞吐量|显存"#,
            #"(?i)reference (?:distribution|model)|policy model|log σ|参考模型|策略模型"#,
            #"(?i)we propose|we introduce|we present|we demonstrate|our approach|本文|我们提出"#,
            #"(?i)training (?:setup|data)|data curation|per document|dataset|corpus|语料|数据集"#
        ]
        let regexes=patterns.compactMap{try? NSRegularExpression(pattern:$0)}
        let boundary=try? NSRegularExpression(pattern:#"(?<=[.!?])\s+(?=[A-Z])|(?<=[。！？])"#)
        var groups=[[FactAudit.Source]](repeating:[],count:regexes.count)
        var fallback=[FactAudit.Source]()
        for (i,page) in pages.enumerated() {
            let text=page.text.replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
            let ns=text as NSString
            let span=NSRange(location:0,length:ns.length)
            let stops=(boundary?.matches(in:text,range:span) ?? []).map{NSMaxRange($0.range)}
            if fallback.count<8,text.count>40 {fallback.append(.init(page:i+1,text:String(text.prefix(400))))}
            for (k,re) in regexes.enumerated() where groups[k].count<16 {
                var end=0
                for m in re.matches(in:text,range:span) where m.range.location>=end {
                    let start=max(stops.last(where:{$0<=m.range.location}) ?? 0,m.range.location-160)
                    let target=min(ns.length,NSMaxRange(m.range)+100)
                    end=min(start+470,stops.first(where:{$0>=target}) ?? ns.length)
                    if end<=start {continue}
                    let quote=ns.substring(with:NSRange(location:start,length:end-start)).trimmingCharacters(in:.whitespaces)
                    groups[k].append(.init(page:i+1,text:quote))
                    if groups[k].count>=16 {break}
                }
            }
        }
        var result=[FactAudit.Source](),length=0
        func add(_ s:FactAudit.Source) {
            guard !result.contains(where:{$0.page==s.page && ($0.text.contains(s.text) || s.text.contains($0.text))}),
                  length+s.text.count<=16500 else {return}
            result.append(s)
            length+=s.text.count
        }
        for source in FactAudit.scopeSources(pages) {add(source)}
        for i in 0..<16 {
            for group in groups where group.indices.contains(i) {add(group[i])}
            if fallback.indices.contains(i) {add(fallback[i])}
        }
        return result
    }
}

extension Study {
    func extractSheet(_ assets:[Illustration]=[]) async throws -> FactSheet {
        await report("提取并定位关键事实")
        let extracted:FactSheet=try await cached("fact-extraction") {
            let sources=FactSheet.excerpts(pages)
            guard !sources.isEmpty else {return FactSheet()}
            let source=sources.enumerated().map{"[\($0.offset+1)] P\($0.element.page) \($0.element.text)"}.joined(separator:"\n")
            let draft:FactSheet.Draft=try await request("""
            从编号原文提取12至18条重要事实。先找实际实验中用已有模型一次生成多个档位数据的原句，若存在，必须单列生成者和全部档位。优先单列例外条款、对照组不同超参、具体用哪个模型生成哪批训练数据和评测排除项。若有例外，默认条件不得写成所有模型。一般性算法步骤不可替代具体实验。source填方括号内的整数证据编号（不是页码），不抄引文。每条须由单个编号完全支持。subject为模型或方法，condition为条件，value为中文结论。condition和value每个数字和符号必须在该来源逐字存在，不得换单位或添加式号。
            首先列出训练样本量（不同模型分列，同一模型的各档长度和对应条数写在同一条）、损失项与权重的对应、超参、实际评测范围及排除项。再给方法假设、输入和参考分布、数据过滤、训练硬件。核心公式可用简明中文解释角色。区分训练上限和实测上限。不要把摘要中的宣传语写成实测数据。非实验论文提取论证和前提。证据不足时少列或为空。
            {"facts":[{"category":"类别","subject":"对象","condition":"条件","value":"事实","source":1}]}
            \(source)
            """,limit:3600) { (sheet:FactSheet.Draft) in sheet.facts.count<=32 }
            return FactSheet.resolve(draft.facts,sources:sources,pages:pages)
        }
        let combined=FactSheet(facts:FactSheet.sampleGroups(pages)+extracted.facts).grounded(in:pages)
        try index.persist(combined,experiments:Experiment.extract(assets))
        try Library.save(combined,to:folder.appendingPathComponent("fact-sheet.json"))
        return combined
    }
}
