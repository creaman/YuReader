import Foundation

enum FactAudit {
    struct Source {
        let page:Int
        let text:String
    }
    struct Edit:Codable {
        let before:String
        let after:String
        let sources:[String]
    }
    struct Response:Codable { let edits:[Edit] }

    // Keep the actual sentence or equation with its neighbouring definitions, including subscripts.
    static func sources(_ pages:[ParsedPage])->[Source] {
        let patterns=[
            #"(?i)(?:collect(?:ed)?|obtain(?:ed)?|comprised? of|contains?|consists? of|采集|收集|样本量|共计).{0,100}\d[\d,.]*[kmb万亿]?\b.{0,110}(?:samples?|examples?|pairs?|instances?|tokens?|documents?|条|样本)"#,
            #"(?:[Α-ω][\p{L}∗′]*\s*\([^)]{1,32}\)\s*[∣|]{2}|[Α-ω]\s*[·⋅×]|[=≈]\s*[Α-ω].{0,90}\(\d+\))"#,
            #"(?i)final (?:training )?(?:objective|loss)|reference distribution|training (?:details|setup)|data curation|learning rate|batch size|training data|训练数据|参考分布|目标函数|损失函数"#,
            #"(?i)we exclude|evaluation length|evaluation benchmark|training samples|data split|test set|实验设置|测试集|评测长度"#
        ]
        var hits=[[Source]](repeating:[],count:patterns.count)
        let regexes=patterns.map{try? NSRegularExpression(pattern:$0)}
        for (i,page) in pages.enumerated() {
            let t=page.text.replacingOccurrences(of:#"-\s*\n\s*(?=[a-z])"#,with:"",options:.regularExpression)
                .replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
            let ns=t as NSString
            for (k,re) in regexes.enumerated() where hits[k].count<12 {
                guard let re else {continue}
                var end=0
                for match in re.matches(in:t,range:NSRange(location:0,length:ns.length)) where match.range.location>=end {
                    let start=max(0,match.range.location-190)
                    end=min(ns.length,NSMaxRange(match.range)+330)
                    hits[k].append(Source(page:i+1,text:ns.substring(with:NSRange(location:start,length:end-start))))
                    if hits[k].count>=12 {break}
                }
            }
        }
        var out=[Source]()
        for n in 0..<12 {
            for group in hits where group.indices.contains(n) {
                out.append(group[n])
                if out.count==16 {return out}
            }
        }
        return out
    }

    static func catalog(_ sources:[Source])->String {
        sources.enumerated().map{"E\($0.offset) P\($0.element.page) \($0.element.text)"}.joined(separator:"\n")
    }

    static func quantities(_ t:String)->Set<String> {
        let pattern = #"(?<![\d.])\d+(?:\.\d+)?(?:[eE][+-]?\d+)?(?:[kKmMbB%万亿])?"#
        guard let re=try? NSRegularExpression(pattern:pattern) else {return []}
        return Set(re.matches(in:t,range:NSRange(t.startIndex...,in:t)).map{(t as NSString).substring(with:$0.range).lowercased()})
    }

    static func symbols(_ t:String)->Set<String> {
        let pattern = #"[Α-ω](?:_?\{?[a-zA-Zθ]{1,4}\}?)?\s*\([^()]{1,32}\)"#
        guard let re=try? NSRegularExpression(pattern:pattern) else {return []}
        return Set(re.matches(in:t,range:NSRange(t.startIndex...,in:t)).map{
            (t as NSString).substring(with:$0.range).replacingOccurrences(of:"∣",with:"|").filter{!" _{}".contains($0)}
        })
    }

    // A neighbouring trend is safe to recompute only when an explicit value pair
    // identifies exactly one pair of rows and both metrics share the same group.
    static func trend(_ sentence:String,assets:[Illustration])->(String,Int?) {
        let pattern = #"(?<![A-Za-z])([A-Za-z][A-Za-z0-9_-]*)\s*(\d+\.\d+)\s*→\s*(\d+\.\d+)\s*(?:而|但|，)\s*([A-Za-z][A-Za-z0-9_-]*)\s*(上升|下降)(?![\d.])"#
        guard let re=try? NSRegularExpression(pattern:pattern),
              let m=re.firstMatch(in:sentence,range:NSRange(sentence.startIndex...,in:sentence)) else {return (sentence,nil)}
        func field(_ i:Int)->String {(sentence as NSString).substring(with:m.range(at:i))}
        var hits=[(String,Int)]()
        for asset in assets {
            guard let rows=asset.rows,let header=rows.first else {continue}
            let names=header.map{$0.components(separatedBy:"/")}
            let left=header.indices.filter{names[$0].last==field(1)}
            guard left.count==1,let a=left.first else {continue}
            let right=header.indices.filter{names[$0].last==field(4) && names[$0].dropLast()==names[a].dropLast()}
            guard right.count==1,let b=right.first else {continue}
            func row(_ value:String)->[String]? {
                let matches=rows.dropFirst().filter{$0.count==header.count && TableReview.number($0[a])==Double(value)}
                return matches.count==1 ? matches.first:nil
            }
            guard let first=row(field(2)),let last=row(field(3)),first != last,
                  let x=TableReview.number(first[b]),let y=TableReview.number(last[b]),
                  first[b].contains("%")==last[b].contains("%") else {continue}
            let change=x<y ? "上升":(x>y ? "下降":"持平")
            hits.append((change+"（"+first[b]+"→"+last[b]+"）",asset.page+1))
        }
        guard hits.count==1,let hit=hits.first,let r=Range(m.range(at:5),in:sentence) else {return (sentence,nil)}
        return (sentence.replacingCharacters(in:r,with:hit.0),hit.1)
    }

    static func supportsScope(_ text:String,proof:String)->Bool {
        let scopes=[
            (#"(?:每(?:个|一|一段)?|各)(?:片段|段落|块|段|分块|短块).{0,16}\d+\s*[个条道]?(?:问题|指令)"#,
             #"(?i)(?:instructions?|questions?)\s+(?:per|for each)\s+(?:short\s+)?(?:chunk|segment|passage)|每(?:个)?(?:片段|分块)"#),
            (#"(?:每篇|每份|每个)文档.{0,18}\d+\s*[个条道]?(?:问题|指令)"#,
             #"(?i)(?:instructions?|questions?)\s+(?:per|for each)\s+document|每[篇份个]文档"#)
        ]
        return scopes.allSatisfy { claim,required in
            text.range(of:claim,options:.regularExpression)==nil || proof.range(of:required,options:.regularExpression) != nil
        }
    }

    // Preserve order, multiplicity, units and comparison direction in prose-only edits.
    static func reviewClaims(_ text:String)->[String] {
        let pattern = #"[+−-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?(?:[kKmMbB%％万亿]|个百分点)?|[零一二两三四五六七八九十百千万]+(?=[个项次类种组条份倍成分步轮页])|高于|低于|上升|下降|提高|降低|增加|减少|超过|不足|优于|劣于|[+−<>≤≥]"#
        guard let re=try? NSRegularExpression(pattern:pattern) else {return [text]}
        return re.matches(in:text,range:NSRange(text.startIndex...,in:text)).map {
            (text as NSString).substring(with:$0.range)
        }
    }

    // Compare whole equations even when the proposed edit touches only one character.
    static func preservesEquations(_ old:String,_ new:String,proof:String="")->Bool {
        func expressions(_ text:String)->[String] {
            text.components(separatedBy:CharacterSet(charactersIn:"。，；：！？\n")).filter {
                $0.contains("=") || $0.contains("＝")
            }.map { s in
                s.replacingOccurrences(of:#"[\p{Han}\s]"#,with:"",options:.regularExpression)
                    .replacingOccurrences(of:"−",with:"-").replacingOccurrences(of:"＝",with:"=")
            }
        }
        let before=expressions(old),after=expressions(new)
        if before==after {return true}
        guard !proof.isEmpty,before.count==after.count else {return false}
        let sources=Set(expressions(proof).map { $0.trimmingCharacters(in:CharacterSet(charactersIn:",.;")) })
        return zip(before,after).allSatisfy { prior,proposed in
            prior==proposed || (!sources.contains(prior) && sources.contains(proposed) &&
                prior.split(separator:"=").first==proposed.split(separator:"=").first)
        }
    }

    // A limited review window cannot establish that the entire paper omits a fact.
    static func acceptsRevision(_ new:String, replacing old:String)->Bool {
        let text=new.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else {return false}
        let missing=#"(?:未(?:曾|明确|具体|详细)?(?:测|评估|进行|验证|开展|给出|提供|报告|披露|提及|说明|列出)|没有(?:给出|提供|报告|披露|提及)|从未|没有(?:测|评估|验证)|资料不足|不作断言)"#
        return text.range(of:missing,options:.regularExpression)==nil || old == text
    }

    static func sentences(_ text:String)->[String] {
        var parts=[String](),start=text.startIndex
        for i in text.indices where "。！？\n".contains(text[i]) {
            parts.append(String(text[start...i]))
            start=text.index(after:i)
        }
        if start<text.endIndex { parts.append(String(text[start...])) }
        return parts
    }

    static func supplement(_ pages:[ParsedPage],body:String)->[Source] {
        let topics=[
            (#"消融|移除|去掉|去除"#,#"(?i)ablation study|impact of .{0,40}loss|removing the|消融实验|去除损失"#),
            (#"并行|硬件|吞吐|显存|GPU|算力|加速卡"#,#"(?i)throughput|sequence parallel|accelerators?|[×x]\s*[AH]\d{3}|吞吐量|显存"#),
            (#"约束|损失|公式|概率|偏好"#,#"(?i)log\s*σ|log\s*sigmoid|final training objective|总损失"#),
            (#"样本|片段|指令|语料"#,#"(?i)triples?|per document|per chunk|每篇文档|每个片段"#)
        ]
        var extra=[Source]()
        for (trigger,pattern) in topics where body.range(of:trigger,options:.regularExpression) != nil {
            var count=0
            for (i,page) in pages.enumerated().reversed() {
                let text=page.text.replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
                guard let r=text.range(of:pattern,options:.regularExpression) else {continue}
                let a=text.index(r.lowerBound,offsetBy:-210,limitedBy:text.startIndex) ?? text.startIndex
                let b=text.index(r.upperBound,offsetBy:390,limitedBy:text.endIndex) ?? text.endIndex
                extra.append(.init(page:i+1,text:String(text[a..<b])))
                count+=1
                if count==2 {break}
            }
        }
        return extra
    }

    // A reversal needs both values in one cited excerpt, not isolated numbers from different comparisons.
    static func supportedDirection(_ from:String,_ to:String,evidence:[Source])->Bool {
        func direction(_ text:String)->Int {
            let negative=#"(?:没有|未见|未获|并无|无|不再|未能|未)(?:[\p{Han}]{0,5})(?:增益|提升|改善|提高)|下降|降低|回落|低于|负增益"#
            if text.range(of:negative,options:.regularExpression) != nil {return -1}
            if text.range(of:"有提升|有增益|获得增益|上升|高于|提高了|提升了|有改善",options:.regularExpression) != nil {return 1}
            return 0
        }
        guard direction(from)*direction(to) == -1 else {return true}
        let pair=#"(?<![A-Za-z\d.])\d+(?:\.\d+)?%?\s*(?:→|升至|降至|到|升到|降到)\s*\d+(?:\.\d+)?%?"#
        guard let range=to.range(of:pair,options:.regularExpression) else {return false}
        let values=quantities(String(to[range]))
        return values.count==2 && evidence.contains { values.isSubset(of:quantities($0.text)) }
    }

    static func apply(_ response:Response,to original:StudyArticle,sources:[Source])->StudyArticle {
        var result=original
        for edit in response.edits.prefix(24) {
            let from=edit.before,to=edit.after
            guard from.count>=4,from != to,acceptsRevision(to,replacing:from),
                  to.count<=from.count+210,!edit.sources.isEmpty,edit.sources.count<=5 else {continue}
            var evidence=edit.sources.compactMap{ key -> Source? in
                guard key.first=="E",let n=Int(key.dropFirst()),sources.indices.contains(n) else {return nil}
                return sources[n]
            }
            guard evidence.count==edit.sources.count,supportedDirection(from,to,evidence:evidence) else {continue}
            if to.contains("log σ") && !from.contains("log σ") {
                let formula=#"log\s*σ"#
                if !evidence.contains(where:{$0.text.range(of:formula,options:.regularExpression) != nil}) {
                    guard let src=sources.first(where:{ candidate in candidate.text.range(of:formula,options:.regularExpression) != nil && original.sections.contains(where:{$0.pages.contains(candidate.page) && $0.paras.contains(where:{$0.contains(from)})})}) else {continue}
                    evidence=[src]
                }
            }
            let proof=evidence.map(\.text).joined(separator:" ")
            guard supportsScope(to,proof:proof),quantities(to).subtracting(quantities(from)).isSubset(of:quantities(proof)),
                  symbols(to).subtracting(symbols(from)).isSubset(of:symbols(proof)) else {continue}
            var matches=[(Int,Int)]()
            for (i,s) in original.sections.enumerated() {
                for (j,p) in s.paras.enumerated() where p.contains(from) {matches.append((i,j))}
            }
            guard matches.count==1,let (i,j)=matches.first else {continue}
            let text=result.sections[i].paras[j]
            guard ![("三元组","四元组"),("四元组","三元组")].contains(where:{from.contains($0.0) && to.contains($0.1)}) else {continue}
            guard text.components(separatedBy:from).count==2 else {continue}
            let revised=text.replacingOccurrences(of:from,with:to)
            guard preservesEquations(text,revised,proof:proof) else {continue}
            result.sections[i].paras[j]=revised
            for src in evidence where !result.sections[i].pages.contains(src.page) {
                result.sections[i].pages.append(src.page)
            }
        }
        return result
    }
}

extension Study {
    func checkFacts(_ article:StudyArticle,quick:Bool,assets:[Illustration]) async throws -> StudyArticle {
        var sources=FactAudit.scopeSources(pages)+FactAudit.tableScopes(assets)+FactAudit.sources(pages)
        await report("核对公式、训练数据与实验条件")
        let body=article.sections.map{$0.paras.joined(separator:"\n")}.joined(separator:"\n\n")
        let direct=FactAudit.numericEvidence(pages,body:body)
        let bound=FactAudit.comparisonSources(assets,pages:pages,body:body)
        sources=direct+bound+sources
        if !quick { sources=FactAudit.startingPoints(pages)+sources }
        sources+=Experiment.conflicts(body,cells:Experiment.extract(assets))
        sources+=FactAudit.supplement(pages,body:body)
        // Retain the complete row so that adjacent metric names cannot silently change scope.
        let quantities=FactAudit.quantities(body)
        for asset in assets where sources.count<40 {
            guard let rows=asset.rows,let header=rows.first else {continue}
            let relevant=rows.dropFirst().filter { row in
                let hits=row.dropFirst().filter{value in
                    value.contains(".") && quantities.contains(value.trimmingCharacters(in:CharacterSet(charactersIn:"♭*% ")))
                }
                return !hits.isEmpty
            }
            guard !relevant.isEmpty else {continue}
            let table=([header]+relevant.prefix(14)).map{$0.joined(separator:" | ")}.joined(separator:"\n")
            sources.append(.init(page:asset.page+1,text:asset.label+"\n"+table))
        }
        guard !sources.isEmpty else {return article}
        let risk=FactAudit.sentences(body).filter { $0.range(of:FactAudit.scopeClaims,options:.regularExpression) != nil }
        let raw=Set(pages.flatMap { FactAudit.quantities($0.text) })
        let unseen=quantities.subtracting(raw).filter{$0.contains(".")}.sorted()
        let context=FactAudit.catalog(sources)+"\n预提取的关键事实，按原文复查并使用上面的E编号。\n"+sheet.summary
        let response:FactAudit.Response=try await cached((quick ? "quick":"deep")+"-facts") {
            try await request("""
            你是逐字核查论文的编辑。只修正有原文证据的事实，保留文风与虚构情境。返回 {"edits":[{"before":"正文中唯一、连续的最短错误片段","after":"替换片段","sources":["E0"]}]}。无错返回空数组。必须逐字复制before，不要用省略号或改写。不要给全文。
            1. 逐式追踪策略与参考端、冻结与可训练参数、输入条件、分子分母、损失项与权重。大小写与上下标敏感，不能用同一符号指不同模型。若无法精确排版，用中文说清角色。区分旧约束与新约束。
            2. 校验训练样本量、模型、档位、单位、过滤与训练配置，注意分别对应的多组数据，区分样本数与每条词元数。明确反查所有“未给出/没有证据/唯一因素”等断言。\(quick ? "速读只纠正已写错的数字，禁止补充非必要参数。":"若有明确训练样本量，在讨论训练数据的段落中简短补全各组对应关系。")数字按证据原样复制，不换算。区分训练、声明与实测范围。多种条件一起变化时删除单因素归因。
            3. 按表头逐列核对所有定性趋势，尤其是未写数字的上升或下降。比较同一指标的基座与微调行，纠正方向，绝不能用相邻列或平均值替代。
            4. 区分按文档和按片段计数、训练多轮数据的组成与偏好分布定义。检查附录训练设备和并行细节。保留虚构示例，不润色、不改变正确的文字。严格区分偏好概率与负对数损失，权重不要从一个项挪到另一个项。对照同一基座的列值，特别核查缩写指标后的“上升/下降”方向。若补充训练样本量必须带模型、档位与单位。
            5. \(FactAudit.scopeRule) 若一句话与另一节或表格有冲突，按原文消解并同时引用两条证据，不能把“未纳入某统计”改成“未评测”。
            6. 每项修改只引直接相关的E编号。不要修改正确内容，不增加新案例。速读尽量精简。
            \(quick ? "" : FactAudit.baselineRule+" 即便算术正确，比较起点错误也必须用原文和表行的 E 编号修订。")
            7. 先复核未在原文匹配的小数 \(unseen)。查同指标正文和图注，有依据的计算差值可以保留。对下列断言逐句反查完整行名与各列，漏项改成举例。不要合并不同训练条件。同名行也可能来自不同实验。
            \(risk.prefix(14).joined(separator:" "))
            证据
            \(context)
            正文
            \(body)
            """,limit:3400) { (r:FactAudit.Response) in r.edits.count<=24 }
        }
        var result=FactAudit.apply(response,to:article,sources:sources)
        for i in result.sections.indices {
            for j in result.sections[i].paras.indices {
                let (text,page)=FactAudit.trend(result.sections[i].paras[j],assets:assets)
                if let page {
                    result.sections[i].paras[j]=text
                    if !result.sections[i].pages.contains(page) {result.sections[i].pages.append(page)}
                }
            }
        }
        return result
    }
}

// Keep exception clauses even when a long appendix would otherwise exceed the prompt budget.
extension FactAudit {
    static func scopeSources(_ pages:[ParsedPage])->[Source] {
        let rules=[
            #"(?i)(?:we |我们)(?:use|utilize|employ|使用|采用).{0,100}(?:generate|生成).{0,45}(?:data|samples|数据).{0,60}\d+[kKmM]"#,
            #"(?i)\bexcept (?:for|that)\b|with the exception|例外|除外"#,
            #"(?i)\b(?:we exclude|excluded from|not included in)\b|排除|不计入"#,
            #"(?i)(?:use|utilize|employ).{0,105}(?:generate|construct|produce).{0,45}(?:data|samples)|生成.{0,20}数据"#,
            #"(?i)ablation study|removing the|消融实验"#
        ]
        let lines=pages.map{$0.text.replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)}
        var out=[Source]()
        for pattern in rules {
            var count=0
            for i in lines.indices.reversed() {
                let text=lines[i]
                guard let hit=text.range(of:pattern,options:.regularExpression) else {continue}
                let left=text.index(hit.lowerBound,offsetBy:-165,limitedBy:text.startIndex) ?? text.startIndex
                let right=text.index(hit.upperBound,offsetBy:180,limitedBy:text.endIndex) ?? text.endIndex
                let start=text[left..<hit.lowerBound].range(of:". ",options:.backwards)?.upperBound ?? left
                let end=text[hit.upperBound..<right].range(of:". ")?.upperBound ?? right
                let excerpt=String(text[start..<end])
                if !out.contains(where:{$0.page==i+1 && $0.text==excerpt}) {
                    out.append(Source(page:i+1,text:excerpt))
                }
                count+=1
                if count==2 {break}
            }
        }
        return out
    }

    static func tableScopes(_ assets:[Illustration])->[Source] {
        assets.compactMap { a in
            guard let rows=a.rows,let header=rows.first,rows.count>1 else {return nil}
            let groups=rows.dropFirst().compactMap { row in
                row.dropFirst().first(where:{$0.range(of:#"^[A-Za-z\u4e00-\u9fff]"#,options:.regularExpression) != nil})
            }
            let names=Set(groups).sorted().prefix(16)
            return Source(page:a.page+1,text:a.label+" 列名 "+header.joined(separator:" / ")+" 分组 "+names.joined(separator:"、"))
        }
    }

    static let scopeRule="同一基准须逐表区分统计范围。主表排除某任务而附录有该任务数据时，两者必须一起说明，不得断言未测。通用方法和实验实际使用的模型不同，以实验设置原句为准，不推演逐轮依赖。超参注明对照组例外。跨节核查相同对象是否出现互斥描述。若实验证据给出数据生成者及多个目标长度，在涉及迭代时明确写出，不能从相邻训练轮次推断。区分基座与微调行的训练长度，不能仅因表中相邻就归到同一条件。"
}

extension Study {
    func scopeGuide(_ assets:[Illustration])->String {
        let sources=FactAudit.scopeSources(pages)+FactAudit.tableScopes(assets)
        guard !sources.isEmpty else {return ""}
        return FactAudit.scopeRule+"\n"+Experiment.conditions(Experiment.extract(assets))+"\n"+sources.prefix(12).map{"P\($0.page) \($0.text)"}.joined(separator:"\n")
    }
}


extension FactAudit {
    struct Continuation {
        let rulePage,tablePage:Int
        let rule,label,checkpoint,start,end:String
        var summary:String {
            let delta=EvidenceAudit.signed((Double(end) ?? 0)-(Double(start) ?? 0))
            return "\(label) 从 \(checkpoint) 继续训练。按原表显示值，\(start) → \(end)，差值 \(delta)。"
        }
    }

    // A training statement must name both the control and the checkpoint. Only accept
    // a unique pair of single-score rows in the same compact block of a table.
    static func continuation(_ pages:[ParsedPage])->Continuation? {
        let pattern = #"(?:^|[.!?]\s+)([A-Za-z][A-Za-z -]{0,40}continuation)\s+(?:keeps training|continues training|starts from|resumes training from)\s+([A-Za-z][A-Za-z0-9_-]{0,20})\b"#
        guard let re=try? NSRegularExpression(pattern:pattern,options:.caseInsensitive) else {return nil}
        var matches=[Continuation]()
        for source in startingPoints(pages) {
            let text=source.text
            for hit in re.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
                let label=(text as NSString).substring(with:hit.range(at:1))
                let checkpoint=(text as NSString).substring(with:hit.range(at:2))
                let rule=(text as NSString).substring(with:hit.range).trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                for (i,p) in pages.enumerated() where p.text.localizedCaseInsensitiveContains(label) && p.text.contains(checkpoint) {
                    let lines=p.text.split(whereSeparator:\.isNewline).map{ $0.trimmingCharacters(in:.whitespaces) }
                    for row in lines.indices where lines[row].caseInsensitiveCompare(label) == .orderedSame {
                        let region=max(0,row-14)..<min(lines.count,row+15)
                        let ids=region.filter{lines[$0]==checkpoint || lines[$0].hasSuffix("("+checkpoint+")")}
                        guard ids.count==1,let start=ids.first,start+1<lines.count,row+1<lines.count,
                              (min(start,row)...max(start,row)).allSatisfy({!lines[$0].lowercased().hasPrefix("table ")}),
                              [start,row].allSatisfy({ k in
                                  lines[k+1].range(of:#"^\d+\.\d+$"#,options:.regularExpression) != nil &&
                                  Double(lines[k+1])?.isFinite==true && (k+2>=lines.count || Double(lines[k+2])==nil)
                              }) else {continue}
                        matches.append(.init(rulePage:source.page-1,tablePage:i,rule:rule,label:label,
                                             checkpoint:checkpoint,start:lines[start+1],end:lines[row+1]))
                    }
                }
            }
        }
        return matches.count==1 ? matches[0]:nil
    }

    static func startingPoints(_ pages:[ParsedPage])->[Source] {
        let pattern=#"(?i)\b(?:matched continuation|continue[sd]? training|keeps? training|starting from|initiali[sz]ed from|resume[sd]? training|trained from|fine-tuned from|start[s]? from)\b|继续训练|从.{1,16}开始训练"#
        guard let re=try? NSRegularExpression(pattern:pattern) else {return []}
        var found=[Source]()
        for (i,page) in pages.enumerated() {
            let text=page.text.replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
            var end=text.startIndex
            for hit in re.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
                guard let range=Range(hit.range,in:text),range.lowerBound>=end else {continue}
                let excerpt=text[range.lowerBound...].prefix(325)
                end=excerpt.endIndex
                found.append(Source(page:i+1,text:String(text[..<range.lowerBound].suffix(115))+excerpt))
                if found.count==8 { return found }
            }
        }
        return found
    }

    static let baselineRule="把训练起点和成绩对照基线分开。对于续训，先从原文找明确从哪一个策略或检查点出发，再按同一模型、同一任务匹配该行分数，重算终点减起点。不要跨消融分组把早期初始化阶段当成续训起点。缺少直接证据则只列终点，不把差值归因于续训。固定最终规则重训也须单独追踪起点。"

    static let scopeClaims = #"只有|唯一|仅有|均未|未列|未报|全部|所有|一致|两项|两个类别|均值|简单平均|并无|不存在|没有列"#

    static func caption(_ asset:Illustration,pages:[ParsedPage])->String {
        guard pages.indices.contains(asset.page),asset.id.count>1 else { return "" }
        let text=pages[asset.page].text.replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
        let kind=asset.rows == nil ? "(?:Figure|Fig\\.?|图)" : "(?:Table|表)"
        let pattern="(?i)"+kind+"\\s*"+NSRegularExpression.escapedPattern(for:String(asset.id.dropFirst()))+"(?![0-9])"
        guard let range=text.range(of:pattern,options:.regularExpression) else {return ""}
        return String(text[range.lowerBound...].prefix(380))
    }

    // Preserve the coordinates of every score even if a different experiment has the same row name.
    static func comparisonSources(_ assets:[Illustration],pages:[ParsedPage],body:String)->[Source] {
        let values=quantities(body)
        var result=[Source](),budget=13000
        for a in assets where budget>0 {
            let context=caption(a,pages:pages)
            guard let rows=a.rows,let header=rows.first else {continue}
            let names=rows.dropFirst().enumerated().map { "r\($0.offset+1) "+($0.element.first ?? "") }
            var lines=[a.key+" "+context, "行索引 "+names.joined(separator:" / ")]
            for (i,row) in rows.dropFirst().enumerated() where row.count==header.count {
                let relevant=row.contains { cell in
                    let v=cell.trimmingCharacters(in:CharacterSet(charactersIn:"*% †‡"))
                    return v.contains(".") && values.contains(v)
                }
                guard relevant else {continue}
                let line="r\(i+1) "+zip(header,row).map{ $0+"="+$1 }.joined(separator:" | ")
                if lines.count<10 { lines.append(line) }
            }
            let text=String(lines.joined(separator:"\n").prefix(min(2600,budget)))
            result.append(Source(page:a.page+1,text:text))
            budget-=text.count
        }
        return result
    }

    static func numericEvidence(_ pages:[ParsedPage],body:String)->[Source] {
        let names=Set(body.matches(of:#/[A-Za-z][A-Za-z0-9_-]{3,}/#).map{String($0.output).lowercased()})
        var result=[Source]()
        for (i,p) in pages.enumerated() {
            let flat=p.text.replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
            let pattern=#"(?i)(?:[+-]?\d+\.\d+\s*(?:percentage |judge )?(?:points?|pp\b|个百分点)|(?:adds?|gain of|提升|增加|下降)\s*\d+\.\d+)"#
            guard let re=try? NSRegularExpression(pattern:pattern) else {continue}
            for m in re.matches(in:flat,range:NSRange(flat.startIndex...,in:flat)).prefix(6) {
                guard let span=Range(m.range,in:flat) else {continue}
                let text=String(flat[..<span.lowerBound].suffix(155))+String(flat[span.lowerBound...].prefix(185))
                let lower=text.lowercased()
                if names.contains(where:{lower.contains($0)}) || !quantities(text).isDisjoint(with:quantities(body)) {
                    result.append(.init(page:i+1,text:text))
                    if result.count==10 { return result }
                }
            }
        }
        return result
    }
}
