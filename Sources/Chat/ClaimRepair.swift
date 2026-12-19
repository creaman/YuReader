import Foundation

extension ChatEngine {
    /// A quote may correct a mistaken local ID only within the supplied evidence.
    static func bound(_ raw:String,links:[SourceLink])->String {
        let parts=raw.components(separatedBy:"<<<")
        guard parts.count==2 else {return raw}
        var targets=[Int:Set<Int>]()
        for row in parts[1].split(separator:"\n") {
            let pair=row.split(separator:"|",maxSplits:1)
            guard pair.count==2,!pair[0].contains("?"),let id=Int(pair[0].filter(\.isNumber)),
                  id>0,id<=links.count,links[id-1].web==nil else {continue}
            let key=FactSheet.key(String(pair[1]))
            guard key.count>=24 else {continue}
            let matches=links.indices.filter{links[$0].web==nil && FactSheet.key(links[$0].excerpt).contains(key)}
            targets[id,default:[]].insert(matches.count==1 ? matches[0]+1:id)
        }
        func remap(_ id:Int)->Int {
            guard let set=targets[id],set.count==1,let value=set.first else {return id}
            return value
        }
        let answer=citations(parts[0]).replacing(#/\[([0-9]+)\]/#) { match in
            guard let id=Int(match.1) else {return String(match.0)}
            return "[\(remap(id))]"
        }
        let rows=parts[1].split(separator:"\n").map { row -> String in
            let pair=row.split(separator:"|",maxSplits:1)
            guard pair.count==2,!pair[0].contains("?"),let id=Int(pair[0].filter(\.isNumber)) else {return String(row)}
            return "\(remap(id))|"+pair[1]
        }
        return answer+"<<<\n"+rows.joined(separator:"\n")
    }

    static func attributionIssues(_ body:String,ids:Set<Int>,links:[SourceLink])->[String] {
        guard !ids.isEmpty,Set(links.map(\.document)).count>1 else {return []}
        let cited=ids.map{links[$0-1]}
        guard !cited.contains(where:{$0.web != nil}) else {return []}
        let names=Set(links.filter{$0.web==nil}.map(\.title)).filter { name in
            name.count>=3 && body.localizedCaseInsensitiveContains(name)
        }
        return names.filter { name in
            !cited.contains{$0.title==name || $0.excerpt.localizedCaseInsensitiveContains(name)}
        }.map{"引用不支持论文归属 "+$0}
    }

    static func mergeRepair(_ kept:(String,[Int:SourceLink]),_ patch:(String,[Int:SourceLink]),links:[SourceLink])->(String,[Int:SourceLink]) {
        let lines=kept.0.components(separatedBy:.newlines)
        var additions=[String]()
        for line in patch.0.components(separatedBy:.newlines) where !line.isEmpty && !line.contains("证据不足") {
            let ids=Set(line.matches(of:#/\[([0-9]+)\]/#).compactMap{Int($0.1)})
            let repeated=(lines+additions).contains { prior in
                let old=Set(prior.matches(of:#/\[([0-9]+)\]/#).compactMap{Int($0.1)})
                return line==prior || (ids==old && Self.duplicateClaim(line,prior))
            }
            if !repeated {additions.append(line)}
        }
        guard !additions.isEmpty else {return kept}
        let answer=(lines+additions).joined(separator:"\n")
        let checked=verify(answer,links:links)
        guard checked.2.isEmpty else {return kept}
        var refs=kept.1
        for (id,source) in patch.1 where additions.contains(where:{$0.contains("[\(id)]")}) {
            if let previous=refs[id],previous.excerpt != source.excerpt {refs[id]=checked.1[id]}
            else {refs[id]=source}
        }
        return (answer,refs)
    }
}
