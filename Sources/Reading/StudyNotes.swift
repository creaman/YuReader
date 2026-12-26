import Foundation

enum TableReview {
    // Only switch baselines when the published change column confirms the direction and scale.
    static func comparison(_ asset:Illustration,pageText:String)->Bool {
        guard let rows=asset.rows,let head=rows.first,head.count==5,(3...16).contains(rows.count),
              head[0].range(of:#"(?i)benchmark|dataset|task|setting|数据集|任务|基准"#,options:.regularExpression) != nil,
              head[4].range(of:#"(?i)change|difference|delta|gain|Δ|变化|增益|差值"#,options:.regularExpression) != nil,
              Set(head[1...3]).count==3 else {return false}
        var scores=[[String]]()
        for row in rows.dropFirst() {
            guard row.count==5,!row[0].isEmpty else {return false}
            let fields=row[1...3].map { $0.trimmingCharacters(in:.whitespaces) }
            let values=fields.compactMap(number)
            guard values.count==3,Set(fields.map{$0.hasSuffix("%")}).count==1,
                  let change=number(row[4].replacingOccurrences(of:"−",with:"-")),
                  abs(values[2]-values[1]-change)<0.011 else {return false}
            scores.append([row[0]]+fields)
        }
        return Evidence.missingValues(in:[Array(head.prefix(4))]+scores,evidence:pageText).isEmpty
    }

    static func number(_ value:String) -> Double? {
        guard let n=Double(value.trimmingCharacters(in:CharacterSet(charactersIn:"♭*% "))),n.isFinite else { return nil }
        return n
    }
    static func warnings(_ rows:[[String]]) -> [String] {
        guard let header=rows.first else { return [] }
        var alerts=[String]()
        for (j,h) in header.enumerated() where h.lowercased().contains("avg") || h.contains("均值") {
            let group=h.split(separator:"/").dropLast().joined(separator:"/")
            let ids=(0..<j).filter { group.isEmpty || header[$0].hasPrefix(group+"/") }
            for row in rows.dropFirst() where row.count==header.count {
                guard let avg=number(row[j]) else { continue }
                let parts=ids.compactMap{number(row[$0])}
                guard parts.count>=2,group.isEmpty || parts.count==ids.count else { continue }
                let mean=parts.reduce(0,+)/Double(parts.count)
                if abs(mean-avg)>0.011 {
                    alerts.append("\(row[0]) · \(h) 原表为 \(row[j])，前列简单平均为 \(String(format:"%.2f",mean))，请核对加权方式及统计范围。")
                }
            }
        }
        return Array(alerts.prefix(4))
    }

    static func locate(_ asset:Illustration,values:[OCRLine],anchors:inout [Citation]) -> [String:Int] {
        guard let rows=asset.rows else { return [:] }
        let b=asset.box
        let points=values.filter { line in
            let r=line.rect
            guard r.count==4,number(line.text) != nil else { return false }
            let x=r[0]+r[2]/2,y=r[1]+r[3]/2
            return x>=b[0]-0.01 && y>=b[1]-0.01 && x<=b[2]+0.01 && y<=b[3]+0.01
        }.sorted { $0.rect[1] < $1.rect[1] }
        var groups=[[OCRLine]]()
        for p in points {
            if let first=groups.last?.first,abs(first.rect[1]-p.rect[1])<first.rect[3]*0.55 {
                groups[groups.count-1].append(p)
            } else { groups.append([p]) }
        }
        var result=[String:Int]()
        var next=0
        for (i,row) in rows.enumerated() where i>0 {
            let ids=row.indices.filter { number(row[$0]) != nil }
            guard ids.count>=2 else { continue }
            for k in next..<groups.count {
                let line=groups[k].sorted { $0.rect[0]<$1.rect[0] }.suffix(ids.count)
                guard line.count==ids.count,zip(line,ids).allSatisfy({number($0.0.text)==number(row[$0.1])}) else { continue }
                for (value,j) in zip(line,ids) {
                    result["\(asset.key)-\(i)-\(j)"]=anchors.count
                    anchors.append(Citation(page:asset.page,quote:nil,rect:value.rect,start:-3,end:-3))
                }
                next=k+1
                break
            }
        }
        return result
    }
}

extension StudyArticle {
    // A single-line PDF transcription can accompany the prose when the variables
    // match in order. Keep the generated explanation intact and skip ambiguous matches.
    static func equationKey(_ text:String)->String {
        text.filter { !$0.isWhitespace && !"+-−·×*_{}^".contains($0) }
    }

    static func sourceEquation(_ explanation:String,pages:[ParsedPage],candidates:[Int])->(Int,String)? {
        guard explanation.contains("=") else {return nil}
        let body=equationKey(explanation)
        var hits=[(Int,String)]()
        for i in Set(candidates).sorted() where pages.indices.contains(i) {
            for line in pages[i].text.split(whereSeparator:\.isNewline) where line.contains("=") {
                let formula=String(line).trimmingCharacters(in:CharacterSet(charactersIn:" ,.;，。"))
                let key=equationKey(formula)
                guard (9...160).contains(key.count),key.firstIndex(of:"=") != key.startIndex,
                      !key.hasSuffix("="),body.contains(key),
                      formula.contains(where:{"+-−".contains($0)}) else {continue}
                hits.append((i,formula))
            }
        }
        return hits.count==1 ? hits.first:nil
    }

    func notes(model:String,assets:[Illustration],pages:[ParsedPage],quick:Bool,
               cells:(Int)->[OCRLine] = {_ in []}, locate:(Int,String)->Citation?) -> [Note] {
        var seen=Set<String>(), output=[Note]()
        var selected=sections
        var numericPages=[Int:[OCRLine]]()
        for asset in assets where asset.rows != nil && numericPages[asset.page]==nil {
            numericPages[asset.page]=cells(asset.page)
        }
        if quick {
            let method=sections.firstIndex { $0.asset?.contains("-F") == true && ($0.caption ?? "").range(of:"流程|步骤|机制|过程|构造",options:.regularExpression) != nil }
                ?? (sections.indices.contains(1) && sections[1].asset?.contains("-F")==true ? 1:nil)
                ?? sections.firstIndex{$0.asset?.contains("-F")==true}
            let table=sections.firstIndex { $0.asset?.contains("-T") == true }
            if let method, let table {
                for i in selected.indices where i != method && i != table { selected[i].asset=nil }
            }
        }
        func normalized(_ text:String)->String { ReadingPolicy.citationKey(text) }
        let texts=pages.map { normalized($0.text) }
        let baseline=quick ? nil:FactAudit.continuation(pages)
        let baselineSection=selected.firstIndex { section in
            section.paras.contains { $0.range(of:"续训|继续训练|continuation",options:.regularExpression) != nil }
        }
        for (i,s) in selected.enumerated() {
            var refs=[Citation]()
            for p in s.pages where pages.indices.contains(p-1) && !refs.contains(where:{$0.page==p-1}) {
                refs.append(locate(p-1,s.quote ?? "") ?? Citation(page:p-1,quote:nil,rect:nil,start:-1,end:-1))
            }
            var passage=Passage(demo:quick ? s.demo:nil,explanation:s.paras.joined(separator:"\n"))
            if let a=assets.first(where:{$0.key==s.asset || $0.id==s.asset}),
               seen.count < (quick ? 2:6),seen.insert(a.key).inserted {
                refs.append(a.citation)
                if let rows=a.rows,let header=rows.first {
                    let ri=s.rows ?? []
                    let valid=ri.count>=2 && ri.count<=6 && Set(ri).count==ri.count &&
                        ri.allSatisfy{$0>0 && rows.indices.contains($0) && rows[$0].count==header.count}
                    let ci=valid ? EvidenceAudit.columns(s.metrics ?? [],header:header,selected:ri.map{rows[$0]}):[]
                    let axis=header.indices.filter { header[$0].range(of:#"(?i)^\d+[km]$"#,options:.regularExpression) != nil }
                    let trend=ci.count>=3 && ci==axis.filter(ci.contains)
                    let numeric=ri.allSatisfy { r in
                        ci.allSatisfy{TableReview.number(rows[r][$0]) != nil}
                    }
                    if !ci.isEmpty && numeric {
                        let labels=header.indices.filter { j in j==0 || (!ci.contains(j) && ri.allSatisfy { TableReview.number(rows[$0][j])==nil }) }
                        let table=([0]+ri).map { r in
                            [labels.map{rows[r][$0]}.joined(separator:" · ")]+ci.map{rows[r][$0]}
                        }
                        passage.table=table
                        var locations=[Citation]()
                        let map=TableReview.locate(a,values:numericPages[a.page] ?? [],anchors:&locations)
                        var links=[String:Int]()
                        for (x,r) in ri.enumerated() {
                            for (y,c) in ci.enumerated() {
                                if let index=map["\(a.key)-\(r)-\(c)"] {
                                    links["detail-\(x+1)-\(y+1)"]=refs.count
                                    refs.append(locations[index])
                                }
                            }
                        }
                        passage.cells=links
                        let unmatched=Evidence.missingValues(in:table,evidence:pages[a.page].text)
                        let comparable = EvidenceAudit.comparableRows(header)
                        if unmatched.isEmpty {
                            passage.chart=trend ? "line":(comparable && s.chart=="delta" && ri.count==2 ? "delta":"table")
                        }
                        else { passage.unchecked=unmatched }
                        let metrics=ci.map{header[$0]}.joined(separator:"、")
                        var caption="\(a.label) · P\(a.page+1)　\(metrics)"
                        if comparable,unmatched.isEmpty,let base=ri.first,let last=ri.last,
                           let j=ci.first(where:{header[$0].lowercased().contains("avg")}) ?? ci.first,
                           let x=TableReview.number(rows[base][j]),let y=TableReview.number(rows[last][j]),
                           (y-x).isFinite,rows[base][j].contains("%")==rows[last][j].contains("%") {
                            let unit=rows[last][j].contains("%") ? " 个百分点":""
                            caption+="。\(header[j]) 下，\(table[ri.count][0]) 相对 \(table[1][0]) 的差值为 \(EvidenceAudit.signed(y-x))\(unit)。"
                        }
                        passage.caption=caption
                    } else { passage.illustrations=[a] }
                } else { passage.illustrations=[a] }
            }
            if i==sections.count-1 {
                let tables=assets.filter{$0.rows != nil}
                var links=passage.cells ?? [:], alerts=[String]()
                for asset in tables {
                    links.merge(TableReview.locate(asset,values:numericPages[asset.page] ?? [],anchors:&refs)){a,_ in a}
                    alerts+=TableReview.warnings(asset.rows ?? []).map{asset.label+" · "+$0}
                }
                if !tables.isEmpty {
                    passage.originals=tables
                    passage.comparisonKey=tables.first { a in
                        pages.indices.contains(a.page) && TableReview.comparison(a,pageText:pages[a.page].text)
                    }?.key
                    passage.cells=links
                    passage.cautions=alerts
                }
            }
            if i==sections.count-1,let sheet=facts {
                var entries=[Passage.FactRow]()
                for fact in sheet.facts where pages.indices.contains(fact.page-1) {
                    let index=fact.page-1
                    entries.append(.init(fact:fact,ref:refs.count))
                    refs.append(locate(index,fact.quote) ?? Citation(page:index,quote:nil,rect:nil,start:-1,end:-1))
                }
                passage.factRows=entries
            }
            if !quick,let (page,formula)=Self.sourceEquation(passage.explanation,pages:pages,candidates:refs.map(\.page)) {
                let position=locate(page,formula)
                passage.sourceEquation=refs.count
                refs.append(Citation(page:page,quote:formula,rect:position?.rect,start:position?.start ?? -1,end:position?.end ?? -1))
            }
            if i==baselineSection,let baseline {
                passage.baseline=baseline.summary
                for (page,quote) in [(baseline.rulePage,baseline.rule),(baseline.tablePage,baseline.label)] {
                    refs.append(locate(page,quote) ?? Citation(page:page,quote:quote,rect:nil,start:-1,end:-1))
                }
            }
            func resolve(_ cue:ReadingCue)->Citation? {
                let q=normalized(cue.quote)
                guard !cue.label.isEmpty,q.count>=8 else { return nil }
                let page:Int
                if cue.page>0,texts.indices.contains(cue.page-1),texts[cue.page-1].contains(q) {
                    page=cue.page-1
                } else {
                    let matches=texts.indices.filter { texts[$0].contains(q) }
                    guard matches.count==1,let match=matches.first else { return nil }
                    page=match
                }
                return locate(page,cue.quote) ?? Citation(page:page,quote:cue.quote,rect:nil,start:-1,end:-1)
            }
            func supported(_ cues:[ReadingCue])->[(ReadingCue,Citation)] {
                cues.compactMap { cue in resolve(cue).map { (cue,$0) } }
            }
            if i==0,quick {
                let items=supported(highlights ?? []).filter { cue,_ in
                    cue.label.matches(of:#/[0-9]+(?:\.[0-9]+)?/#).allSatisfy { match in
                        cue.quote.matches(of:#/[0-9]+(?:\.[0-9]+)?/#).contains { $0.output==match.output }
                    }
                }.prefix(2)
                passage.highlights=items.map(\.0)
                passage.highlightRefs=items.map { pair in defer { refs.append(pair.1) }; return refs.count }
            }
            if let diagram=s.diagram {
                let items=supported(diagram.items).prefix(4)
                if items.count>=2 {
                    passage.diagram=ReadingDiagram(kind:diagram.kind,items:items.map(\.0))
                    passage.cueRefs=items.map { pair in defer { refs.append(pair.1) }; return refs.count }
                }
            }
            var phrases=[String:Int]()
            for (cue,ref) in supported(s.links ?? []) where cue.label.count>=2 && passage.explanation.contains(cue.label) && phrases[cue.label]==nil {
                phrases[cue.label]=refs.count
                refs.append(ref)
            }
            passage.phrases=phrases
            passage.anchors=refs
            output.append(Note(id:i,passages:[passage],model:model,overview:lead,title:title,topicCount:sections.count,chapter:s.title,isQuick:quick,topics:s.topics))
        }
        return output
    }
}
