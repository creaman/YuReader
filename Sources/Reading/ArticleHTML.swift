import Foundation
extension String {
    var escaped: String {
        replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

extension Citation {
    func markup(_ i:Int,translated:Bool) -> String {
        let box = rect.map { " data-box='" + $0.map { String($0*100) }.joined(separator:",") + "'" } ?? ""
        let data = "class='source' data-page='\(page)' data-ref='\(i)'"
        var html = "<div class='citation'><span>P\(page+1) · \(rect == nil ? "页定位" : start == -2 ? "图表" : start < 0 ? "OCR" : "原文摘录")</span>"
        html += "<button \(data) data-lang='2'\(box)>原文 ↗</button>"
        if translated { html += "<button \(data) data-lang='3' title='优先定位译文段落，未匹配时跳到对应区域'>中文 ↗</button>" }
        if let quote { html += "<details><summary>摘录</summary><p>\(quote.escaped)</p></details>" }
        return html + "</div>"
    }
}

enum ArticleHTML {
    struct IllustrationImage {
        let base64: String
        let width: Int
        let height: Int

        // Reserve space before WebKit decodes images above the restored bookmark.
        var attributes: String {
            "width='\(width)' height='\(height)' src='data:image/jpeg;base64,\(base64)'"
        }
    }

    static func layered(_ text:String)->String {
        var parts=text.split(whereSeparator:\.isNewline).map(String.init)
        if parts.count==1,text.count>180 {
            let sentences=FactAudit.sentences(text)
            if sentences.count>1 {
                var intro=sentences[0],next=1
                while intro.count<80,next<sentences.count-1 {
                    intro+=sentences[next]
                    next+=1
                }
                parts=[intro,sentences.dropFirst(next).joined()]
            }
        }
        guard let intro=parts.first,parts.count>1 else {return paragraphs(text)}
        var html="<div class='conclusion'>"+paragraphs(intro)+"</div>"
        var groups=[(String,String)]()
        for line in parts.dropFirst() {
            let label:String
            if line.range(of:"反例|反证|失效|外推|局限|假设不成立|证伪|适用边界",options:.regularExpression) != nil {label="反例与局限"}
            else if line.range(of:"[πλβσθ]|推导|似然|公式|KL散度",options:.regularExpression) != nil {label="公式与推导"}
            else if line.range(of:"消融|基座|基线|评测|对照组|训练|实验|均值|[0-9]+[.][0-9]+",options:.regularExpression) != nil {label="实验细节"}
            else if line.range(of:"例如|示例|例子|虚构|情景",options:.regularExpression) != nil {label="案例说明"}
            else {label="展开说明"}
            if groups.last?.0==label {groups[groups.count-1].1+="\n"+line}
            else {groups.append((label,line))}
        }
        for (label,body) in groups {
            html+="<details class='reasoning'><summary>\(label)</summary>"+paragraphs(body)+"</details>"
        }
        return html
    }

    static func paragraphs(_ text:String) -> String {
        var html = "", line = ""
        for c in text {
            if !c.isNewline { line.append(c) }
            if c.isNewline || (line.count >= 110 && "。？！".contains(c)) {
                if !line.isEmpty { html += "<p>\(line.escaped)</p>" }
                line = ""
            }
        }
        return html + (line.isEmpty ? "" : "<p>\(line.escaped)</p>")
    }

    static func authors(_ firstPage:String) -> String {
        let lines = firstPage.split(separator:"\n").prefix(36).map { $0.trimmingCharacters(in:.whitespaces) }
        var people = [String](), institutions = [String]()
        for i in lines.indices where i > 0 {
            if lines[i].lowercased() == "abstract" { break }
            if lines[i].range(of:#"(?i)\b(university|institute of technology|universität)\b"#,options:.regularExpression) != nil,
               lines[i-1].range(of:#"^\p{Lu}[\p{L}.'-]+(?: \p{Lu}[\p{L}.'-]+){1,3}$"#,options:.regularExpression) != nil {
                people.append(lines[i-1])
                if !institutions.contains(lines[i]) { institutions.append(lines[i]) }
            }
        }
        var result = ""
        if !people.isEmpty { result += "<div class='credits'>\(people.joined(separator:"、").escaped)　·　\(institutions.joined(separator:" / ").escaped)</div>" }
        if let r = firstPage.range(of:#"arXiv:\s*\d{4}\.\d{4,5}(?:v\d+)?(?:\s+\[[^\]\n]{1,30}\])?(?:\s+\d{1,2} [A-Za-z]+ \d{4})?"#,options:.regularExpression) {
            result += "<div class='byline'>\(String(firstPage[r]).escaped)</div>"
        }
        return result
    }

    static func table(_ rows:[[String]], passage:Passage? = nil) -> String {
        var html = "<div class='grid'><table>"
        for (i,row) in rows.enumerated() {
            let tag = i == 0 ? "th" : "td"
            html += "<tr>"
            for (j,value) in row.enumerated() {
                if let index=passage?.cells?["detail-\(i)-\(j)"],let refs=passage?.anchors,
                   refs.indices.contains(index),let rect=refs[index].rect {
                    let box=rect.map{String($0*100)}.joined(separator:",")
                    html+="<td><button class='source' data-page='\(refs[index].page)' data-lang='2' data-ref='\(index)' data-box='\(box)'>\(value.escaped)</button></td>"
                } else { html += "<\(tag)>\(value.escaped)</\(tag)>" }
            }
            html += "</tr>"
        }
        return html + "</table></div>"
    }

    // Flag inconsistent absolute deltas without rewriting possibly different experimental conditions.
    static func differenceWarnings(_ text:String)->[String] {
        let pattern = #"(?<![\d.,+−-])(\d+\.\d+)\s*(?:→|到|至)\s*(\d+\.\d+)\s*(?:的|为|[（(])\s*([+−-]\d+\.\d+)(?![\d.]|\s*[%％倍])"#
        guard let re=try? NSRegularExpression(pattern:pattern) else {return []}
        return re.matches(in:text,range:NSRange(text.startIndex...,in:text)).compactMap { hit -> String? in
            let values=(1...3).map{(text as NSString).substring(with:hit.range(at:$0))}
            guard let a=Double(values[0]),let b=Double(values[1]),
                  let d=Double(values[2].replacingOccurrences(of:"−",with:"-")),
                  a.isFinite,b.isFinite,d.isFinite else {return nil}
            let margin=values.reduce(0.0) { sum,x in
                sum+0.5*pow(10.0,-Double(x.split(separator:".").last?.count ?? 0))
            }
            guard abs(b-a-d)>margin+1e-8 else {return nil}
            return "请核对比较条件。按文中显示值，\(values[1]) 减 \(values[0]) 为 \(EvidenceAudit.signed(b-a))，与所述 \(values[2]) 不符。"
        }
    }

    static func demo(_ example:ReadingDemo)->String {
        guard example.valid else { return "" }
        var html="<aside class='trial'><small>虚构示意 · 每次拿掉一项，比较答案</small><h4>\(example.prompt.escaped)</h4>"
        for item in example.items {
            html+="<button type='button' aria-pressed='true'><span>\(item.label.escaped)</span></button>"
            html+="<div hidden><b>\(item.without.escaped)</b><p>\(item.reason.escaped)</p></div>"
        }
        html+="<div class='intact' hidden><b>\(example.full.escaped)</b></div>"
        html+="<div class='original-answer' hidden>完整记录　\(example.full.escaped)</div>"
        html+="<div class='answer' aria-live='polite'><b>\(example.full.escaped)</b></div>"
        return html+"<button class='restore' disabled>恢复全部</button></aside>"
    }

    static func narrative(_ p:Passage,quick:Bool,crop:(Int,[Double])->IllustrationImage?)->String {
        guard let refs=p.anchors,quick || p.sourceEquation != nil || p.diagram != nil || p.phrases?.isEmpty==false || p.highlights?.isEmpty==false else {
            return layered(p.explanation)
        }
        func link(_ index:Int,_ style:String,_ body:String)->String {
            guard refs.indices.contains(index) else { return body }
            let ref=refs[index]
            let box=ref.rect.map { " data-box='"+$0.map { String($0*100) }.joined(separator:",")+"'" } ?? ""
            return "<button class='source \(style)' data-page='\(ref.page)' data-ref='\(index)' data-lang='1' title='查看第 \(ref.page+1) 页'\(box)>\(body)</button>"
        }
        func tiles(_ items:[ReadingCue],_ ids:[Int],_ kind:String)->String {
            guard !items.isEmpty else { return "" }
            let stepper=quick && (kind=="flow" || kind=="parts") ? " steps":""
            var html="<div class='tiles \(kind)\(stepper)'>"
            for (item,index) in zip(items,ids) {
                html+=link(index,"tile","<b>\(item.label.escaped)</b><span>\(item.detail.escaped)</span>")
            }
            return html+"</div>"
        }
        var html=tiles(p.highlights ?? [],p.highlightRefs ?? [],"metrics")
        var terms=p.phrases ?? [:]
        let paragraphs=p.explanation.split(whereSeparator:\.isNewline)
        for (i,text) in paragraphs.enumerated() {
            if let index=p.sourceEquation,refs.indices.contains(index),let formula=refs[index].quote,
               StudyArticle.equationKey(String(text)).contains(StudyArticle.equationKey(formula)) {
                let hint="原文公式 · P\(refs[index].page+1)　请以原文符号为准"
                let ref=refs[index]
                if let r=ref.rect,r.count==4,r[2]>0,r[3]>0,
                   let jpeg=crop(ref.page,[max(0,r[0]-0.01),max(0,r[1]-0.01),min(1,r[0]+r[2]+0.01),min(1,r[1]+r[3]+0.01)]) {
                    html+="<aside class='equation'>"+link(index,"",hint)+"<figure data-original='\(ref.page)'><img alt='原文公式' \(jpeg.attributes)></figure></aside>"
                } else {
                    html+="<aside class='equation'><small>\(hint)</small><br>"+link(index,"ink",formula.escaped)+"</aside>"
                }
            }
            var rest=text
            html += !quick && i==0 ? "<p class='finding'>":"<p>"
            while !terms.isEmpty {
                var key=""
                var first=rest.endIndex
                for term in terms.keys {
                    guard let hit=rest.range(of:term) else { continue }
                    if hit.lowerBound<first || (hit.lowerBound==first && term.count>key.count) {
                        key=term
                        first=hit.lowerBound
                    }
                }
                guard let index=terms.removeValue(forKey:key),let range=rest.range(of:key) else { break }
                html+=String(rest[..<range.lowerBound]).escaped+link(index,"ink",key.escaped)
                rest=rest[range.upperBound...]
            }
            html+=String(rest).escaped+"</p>"
            if i==0,quick,let example=p.demo { html+=demo(example) }
            if i==0,let d=p.diagram {
                let kind=["flow","parts","compare","experiment","formula"].contains(d.kind) ? d.kind:"parts"
                html+=tiles(d.items,p.cueRefs ?? [],kind)
            }
        }
        return html
    }

    static func render(_ notes:[Note],title:String,pages:Int,translated:Bool,firstPage:String = "",
                       crop:(Int,[Double])->IllustrationImage?) -> String {
        guard let first = notes.first else { return "" }
        let passages = notes.flatMap(\.passages)
        let words = passages.reduce(0){$0+$1.explanation.count}
        var html = ""
        for note in notes {
            html += "<section id='p\(note.id)'>"
            if note.id == 0 {
                html += "<header>\(first.isQuick ? "论文速读":"论文精读")　/　\(title.escaped)</header>"
                let heading=first.title ?? title
                if first.isQuick,heading.count>30,let split=heading.firstIndex(where:{"，：".contains($0)}),
                   heading.distance(from:heading.startIndex,to:split)>=9 {
                    html+="<h1>\(String(heading[..<split]).escaped)</h1><p class='subtitle'>\(String(heading[heading.index(after:split)...]).escaped)</p>"
                } else { html+="<h1>\(heading.escaped)</h1>" }
                if first.isQuick,let lead=first.overview { html += "<p class='lead'>\(lead.escaped)</p>" }
                html += authors(firstPage)
                html += "<div class='byline'>原文 \(pages) 页　·　\(notes.count) 个问题　·　约 \(max(1,(words+349)/350)) 分钟读完</div>"
                if !first.isQuick,let lead = first.overview { html += "<p class='lead'>\(lead.escaped)</p>" }
                if !first.isQuick,notes.count>1 {
                    html+="<details class='route' open><summary>阅读路线</summary>"
                    for (n,item) in notes.enumerated() {
                        html+="<button data-section='\(item.id)'><b>\(n+1)</b>\(item.chapter.escaped)</button>"
                    }
                    html+="</details>"
                }
            }
            html += "<div class='ordinal'>\(String(format:"%02d",note.id+1))　/　\(String(format:"%02d",notes.count))</div><h3>\(note.chapter.escaped)</h3>"
            for (part,p) in note.passages.enumerated() {
                html += "<article data-page='\(note.id)' data-part='\(part)'>"
                html += narrative(p,quick:first.isQuick,crop:crop)
                if let baseline=p.baseline {
                    html+="<aside><strong>核对续训起点</strong><p>\(baseline.escaped)</p></aside>"
                }
                for warning in differenceWarnings(p.explanation) { html+="<blockquote>\(warning.escaped)</blockquote>" }
                if let rows = p.table {
                    if let style=p.chart,["line","delta","bars","table"].contains(style) {
                        html+="<div class='plot' data-style='\(style)'></div>"
                    }
                    html += table(rows,passage:p)
                    if let caption=p.caption { html+="<figcaption>\(caption.escaped)</figcaption>" }
                }
                if let warning = p.unchecked { html += "<blockquote>请核对原表，未匹配的数值有 \(warning.joined(separator:"、").escaped)</blockquote>" }
                let refs = p.anchors ?? []
                if let chain=p.lessonRefs, !chain.isEmpty {
                    html+="<details class='lesson'><summary>沿原文核对案例 · \(chain.count) 处摘录</summary><ol>"
                    for i in chain where refs.indices.contains(i) {
                        let c=refs[i]
                        let target=Citation(page:c.page,quote:nil,rect:c.rect,start:c.start,end:c.end)
                        html+="<li>\(c.quote?.escaped ?? "")\(target.markup(i,translated:translated))</li>"
                    }
                    html+="</ol></details>"
                }
                for (position,asset) in (p.illustrations ?? []).enumerated() {
                    let collapsed = position > 0 && (p.illustrations?.count ?? 0) > 2
                    html += "<div class='exhibit' id='\(asset.key)'>"
                    if collapsed { html += "<details><summary>展开\(asset.label.escaped)　\(String(asset.read.prefix(36)).escaped)…</summary>" }
                    html += "<div class='kicker'>\(asset.label.escaped)　/　P\(asset.page+1)</div>"
                    if let jpeg = crop(asset.page,asset.crop) {
                        html += "<figure data-original='\(asset.page)'><img alt='\(asset.label.escaped.replacingOccurrences(of:"'",with:"&#39;"))' \(jpeg.attributes)></figure>"
                    }
                    html += "<figcaption>\(asset.read.escaped)</figcaption>"
                    if let rows = asset.rows {
                        html += "<details><summary>交互对比与识别数据 · 以原表为准</summary>" + table(rows) + "</details>"
                    }
                    if let i = refs.firstIndex(of:asset.citation) { html += refs[i].markup(i,translated:translated) }
                    if collapsed { html += "</details>" }
                    html += "</div>"
                }
                let factRefs=Set((p.factRows ?? []).map(\.ref))
                let extra=(p.cueRefs ?? []).count+(p.highlightRefs ?? []).count+(p.phrases ?? [:]).count
                let ordinary = refs.indices.dropLast(extra+(p.lessonRefs?.count ?? 0)).filter { refs[$0].start >= -1 && !factRefs.contains($0) }
                if !ordinary.isEmpty {
                    html += "<details class='refs'><summary>核对出处　" + Set(ordinary.map { refs[$0].page+1 }).sorted().map { "P\($0)" }.joined(separator:" · ") + "</summary>"
                    for i in ordinary { html += refs[i].markup(i,translated:translated) }
                    html += "</details>"
                }
                if p.comparisonKey != nil { html+="<aside class='comparison'></aside>" }
                if let facts=p.factRows,!facts.isEmpty {
                    html+="<details class='facts'><summary>关键事实与原文　\(facts.count) 条</summary>"
                    html+="<p>以下条件和数值由模型提取，点击原文可核对上下文。</p>"
                    html+="<div class='grid'><table><thead><tr><th>对象与条件</th><th>关键事实</th><th>出处</th></tr></thead><tbody>"
                    for entry in facts where refs.indices.contains(entry.ref) {
                        let f=entry.fact
                        html+="<tr><td><small>\(f.category.escaped)</small><br><b>\(f.subject.escaped)</b><br>\(f.condition.escaped)</td>"
                        html+="<td>\(f.value.escaped)<details><summary>摘录</summary>\(f.quote.escaped)</details></td>"
                        let ref=refs[entry.ref]
                        let link=Citation(page:ref.page,quote:nil,rect:ref.rect,start:ref.start,end:ref.end)
                        html+="<td>\(link.markup(entry.ref,translated:translated))</td></tr>"
                    }
                    html+="</tbody></table></div></details>"
                }
                if let tables=p.originals {
                    html+=first.isQuick ? "<details class='appendix'><summary>查看原表与核对说明</summary>":"<h2>核对原表</h2>"
                    for caution in p.cautions ?? [] { html+="<blockquote>\(caution.escaped)</blockquote>" }
                    for a in tables {
                        let marker=a.key==p.comparisonKey ? " data-compare":""
                        html+="<details class='raw'\(marker)><summary>\(a.label) · P\(a.page+1)</summary><div class='grid'><table>"
                        for (r,row) in (a.rows ?? []).enumerated() {
                            html+="<tr>"
                            for (c,text) in row.enumerated() {
                                if let index=p.cells?["\(a.key)-\(r)-\(c)"],refs.indices.contains(index),let rect=refs[index].rect {
                                    let box=rect.map{String($0*100)}.joined(separator:",")
                                    html+="<td><button class='source' data-page='\(a.page)' data-lang='2' data-ref='\(index)' data-box='\(box)'>\(text.escaped)</button></td>"
                                } else { html += r==0 ? "<th>\(text.escaped)</th>" : "<td>\(text.escaped)</td>" }
                            }
                            html+="</tr>"
                        }
                        html+="</table></div>"
                        if let jpeg=crop(a.page,a.crop) { html+="<figure data-original='\(a.page)'><img alt='原表' \(jpeg.attributes)></figure>" }
                        html+="</details>"
                    }
                    if first.isQuick { html+="</details>" }
                }
                html += "</article>"
            }
            html += "</section>"
        }
        return html
    }
}
