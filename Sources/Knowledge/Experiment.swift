import Foundation

/// Coordinates are one-based data row and zero-based column. Keep the original displayed value.
struct Experiment: Equatable, Codable {
    let table,model,training,evaluation,dataset,metric,value:String
    let page,row,column:Int

    static func extract(_ assets:[Illustration])->[Self] {
        var results=[Self]()
        for asset in assets {
            guard let rows=asset.rows,let head=rows.first,head.count>1 else {continue}
            func field(_ pattern:String)->Int? {
                head.firstIndex{$0.range(of:pattern,options:.regularExpression) != nil}
            }
            let train=field(#"(?i)(?:train|claim|训练|声明|标称).*(?:len|长度|窗口)"#)
            let group=field(#"(?i)^(?:category|task|metric|benchmark|dataset|任务|类别|指标|数据集)$"#)
            let test=field(#"(?i)(?:test|eval|实测|评测).*(?:len|长度|窗口)"#)
            let model=field(#"(?i)^(model|method|system|模型|方法)$"#) ?? 0
            let reserved=Set([train,group,test,model].compactMap{$0})
            for r in rows.indices.dropFirst() {
                let cells=rows[r]
                guard cells.count==head.count,!cells[model].isEmpty else {continue}
                for j in head.indices where !reserved.contains(j) {
                    let value=cells[j].trimmingCharacters(in:CharacterSet(charactersIn:"♭*%％ †‡"))
                    guard let n=Double(value),n.isFinite else {continue}
                    let parts=head[j].components(separatedBy:"/")
                    let name=parts.last ?? head[j]
                    let axis=name.range(of:#"(?i)^\s*\d+(?:\.\d+)?\s*[km]\s*$"#,options:.regularExpression) != nil
                    let category=group.map{cells[$0]} ?? ""
                    let dataset=parts.count>1 ? parts.dropLast().joined(separator:"/"):category
                    let metric=axis && !category.isEmpty ? category:name
                    let evaluation=test.map{cells[$0]} ?? (axis ? name:"")
                    results.append(Self(table:asset.key,model:cells[model],training:train.map{cells[$0]} ?? "",
                                        evaluation:evaluation,dataset:dataset,metric:metric,value:cells[j],
                                        page:asset.page+1,row:r,column:j))
                }
            }
        }
        return results
    }

    static func conditions(_ cells:[Self])->String {
        var seen=Set<String>(),lines=[String]()
        for c in cells where !c.training.isEmpty && seen.insert(c.table+"#"+String(c.row)).inserted {
            lines.append("\(c.table) r\(c.row) \(c.model) = \(c.training)")
        }
        guard !lines.isEmpty else {return ""}
        return "训练或标称长度按行绑定，基座也必须单独核对，不能将不同长度合称同长度训练。\n"+lines.prefix(24).joined(separator:"\n")
    }

    /// Use only unambiguous scores from the same table column as counterevidence.
    static func conflicts(_ body:String,cells:[Self])->[FactAudit.Source] {
        let numbers=Dictionary(grouping:cells,by:{$0.value.trimmingCharacters(in:CharacterSet(charactersIn:"♭*%％ †‡"))})
        var out=[FactAudit.Source]()
        for sentence in FactAudit.sentences(body) {
            let matches=FactAudit.quantities(sentence).compactMap { n -> Self? in
                guard n.contains("."),let group=numbers[n],group.count==1 else {return nil}
                return group.first
            }
            let groups=Dictionary(grouping:matches,by:{$0.table+"#"+String($0.column)})
            for key in groups.keys.sorted() {
                guard let group=groups[key],Set(group.map(\.training).filter{!$0.isEmpty}).count>1 else {continue}
                let lines=group.sorted{$0.row<$1.row}.map{"\($0.model) [\($0.training)] \($0.dataset)/\($0.metric) = \($0.value)"}
                out.append(.init(page:group[0].page,text:"训练或标称长度不同 "+lines.joined(separator:"；")))
                if out.count==6 {return out}
            }
        }
        return out
    }
}
