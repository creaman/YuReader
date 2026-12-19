import Foundation

struct AnswerRequirements {
    let topics:[String]
    let paperCount:Int

    init(_ question:String,library:Bool) {
        topics=question.replacingOccurrences(of:#"以及|并且|同时|和|与"#,with:"；",options:.regularExpression).components(separatedBy:CharacterSet(charactersIn:"？?；;、，,\n"))
            .map{$0.trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty}
        let count=question.firstMatch(of:#/([两二三四234])\s*(?:篇|种|项|个)(?:不同的?)?/#)
        paperCount=library ? (count.flatMap{Int($0.1) ?? ["两":2,"二":2,"三":3,"四":4][String($0.1)]} ?? 1):1
    }

    var instructions:String {
        let list=topics.prefix(6).joined(separator:"；")
        let scope=paperCount>1 ? "要求列举 \(paperCount) 项，逐项写出方法名及论文来源，优先不同研究。":""
        return "对每一项核对对象、条件、数值及单位，已找到的事实必须写入正文。作答前逐项检查 \(list)。\(scope) 只回答所问维度，避免扩展超参或公式。若缺少必要事实，在 <<< 后另起一行写 ?|缺失项的英文检索词。"
    }

    func missing(_ raw:String,refs:[Int:SourceLink])->String? {
        if let tail=raw.components(separatedBy:"<<<").dropFirst().first {
            let queries=tail.split(separator:"\n").map{$0.trimmingCharacters(in:.whitespaces)}.filter{$0.hasPrefix("?|")}
            let query=queries.prefix(3).map{String($0.dropFirst(2).prefix(100))}.joined(separator:" ")
            if !query.isEmpty {return query}
        }
        if paperCount>1 && Set(refs.values.map(\.document)).count<paperCount {
            return topics.joined(separator:" ")
        }
        return nil
    }
}

extension ChatEngine {
    static func withAbstracts(_ hits:[SourceLink],docs:[ChatDocument])->[SourceLink] {
        var result=[SourceLink]()
        for id in Set(hits.map(\.document)).sorted().prefix(8) {
            guard let doc=docs.first(where:{$0.id==id}),let index=ChatCatalog.shared.lookup(doc.file),
                  let chunk=index.chunks.prefix(3).first(where:{$0.page==0 && $0.text.localizedCaseInsensitiveContains("abstract")}) ?? index.chunks.first,
                  chunk.page==0 else {continue}
            let link=SourceLink(document:id,title:doc.title,page:0,excerpt:chunk.text)
            if !hits.contains(link) {result.append(link)}
        }
        return result+hits
    }
}
