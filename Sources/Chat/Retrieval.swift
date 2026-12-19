import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ChatRange:String,Codable,CaseIterable {
    case current = "当前论文", strict = "仅当前论文", library = "知识库", compare = "对比阅读"
}

struct ChatDocument {
    let id,title:String
    let file:URL
    var pages:[ParsedPage]? = nil
}

struct SourceLink:Codable,Equatable {
    var document,title:String
    var page:Int
    var excerpt:String
    var web:URL? = nil
    var kind = "正文"
    var anchor: String?
    var navigationQuote: String {
        guard let anchor, !anchor.isEmpty, excerpt.contains(anchor) else {return excerpt}
        return anchor
    }
    var label:String { web == nil ? "\(title) · 第 \(page+1) 页 · \(kind)" : title }
}

struct Conversation:Identifiable,Codable {
    var id=UUID()
    var title=""
    var range:ChatRange
    var ids:[String]
    var turns=[Turn]()
    struct Turn:Identifiable,Codable {
        var id=UUID()
        let question,answer:String
        let sources:[Int:SourceLink]
        var notice:String=""
        var reading:ReadingContext?
        var usage=[Int]()
        var seconds:Double=0
        var stages:[String:TokenMeter.Stage]? = nil
        var stageSummary:String {
            guard let stages else {return "此记录未保存分阶段统计"}
            let labels=[("plan","论文与维度规划"),("rewrite","改写"),("vector","向量查询"),("search","检索"),("rank","重排与证据判断"),
                        ("web","网络搜索"),("extract","逐篇提取"),("synthesis","比较归纳"),("answer","生成"),
                        ("local","本地校验"),("review","语义复核"),("recover","补查改写"),
                        ("recoverVector","补查向量"),("recoverSearch","补查检索"),("repair","修复")]
            let lines=labels.compactMap { key,label -> String? in
                guard let stage=stages[key], stage.usage.count==4 else {return nil}
                return String(format:"%@  %.2f 秒 · %d Token",label,stage.seconds,stage.usage[0]+stage.usage[1])
            }
            return (lines+["各阶段累计计时，并行任务可能重叠。"]).joined(separator:"\n")
        }
    }
}

extension Client {
    var vectorProfile:String { base.absoluteString + "\n" + model }
}

/// Only retain a bounded shortlist. The library's paper list is the authoritative allowlist.
struct ChatRetrieval {
    let query:String
    let vector:[Float]?
    let profile:String?
    let comparing:Bool
    var reading:ReadingContext?

    func candidates(_ documents:[ChatDocument]) throws -> [SourceLink] {
        let words=Set(KnowledgeIndex.terms(query))
        var groups=[(Double,[SourceLink])]()
        for doc in try LibrarySearch.shared.shortlist(documents,query:query,vector:vector,profile:profile) {
            try Task.checkCancellation()
            let index:KnowledgeIndex
            if let pages=doc.pages {
                index=KnowledgeIndex(identity:"preview",chunks:Evidence.split(pages),vectors:[])
            } else {
                guard let stored=ChatCatalog.shared.lookup(doc.file) else {
                    if comparing || documents.count==1 {throw ReaderError("无法读取 \(doc.title) 的索引，请重新加入知识库。")}
                    continue
                }
                index=stored
            }
            let compatible = profile != nil && index.profile == profile
            var preferred=Set<Int>()
            if let reading,reading.document==doc.id {
                for topic in reading.topics {
                    for page in topic.pages where page>0 { preferred.insert(page-1) }
                }
            }
            let hits=index.search(query:query,vector:compatible ? vector:nil,pages:preferred,limit:12)
            var items=[SourceLink]()
            func add(_ page:Int,_ text:String,_ kind:String) {
                guard page>=0,!text.isEmpty,!items.contains(where:{$0.page==page && $0.excerpt==text}) else {return}
                items.append(SourceLink(document:doc.id,title:doc.title,page:page,excerpt:text,kind:kind))
            }
            let facts=(try? KnowledgeStore(doc.file).matches(query,facts:true)) ?? []
            for i in facts.prefix(2) where index.facts.indices.contains(i) {
                let f=index.facts[i]
                add(f.page-1,f.quote,"事实")
            }
            let cells=index.experiments.map { e -> (Int,Experiment,String) in
                let text=[e.table,e.model,e.training,e.evaluation,e.dataset,e.metric,e.value].joined(separator:" ")
                return (words.intersection(KnowledgeIndex.terms(text)).count,e,text)
            }.filter{$0.0>0}.sorted{$0.0>$1.0}
            for (_,e,text) in cells.prefix(2) {
                add(e.page-1,text,"表格 · 行\(e.row) 列\(e.column+1)")
            }
            for hit in hits { add(hit.chunk.page,hit.chunk.text,"正文") }
            if items.isEmpty, documents.count==1 || comparing {
                for c in index.chunks.prefix(4) {add(c.page,c.text,"正文")}
            }
            guard !items.isEmpty else {continue}
            var score=Double(words.intersection(KnowledgeIndex.terms(doc.title)).count)
            if compatible,let v=vector {
                for x in index.vectors where x.count==v.count {
                    let dot=zip(x,v).reduce(Float(0)){$0+$1.0*$1.1}
                    score=max(score,Double(dot))
                }
            }
            score += hits.first?.score ?? 0
            groups.append((score,items))
            groups.sort{$0.0>$1.0}
            if groups.count>8 {groups.removeLast()}
        }
        return (0..<16).flatMap { i in groups.compactMap { $0.1.indices.contains(i) ? $0.1[i]:nil } }
    }
}

protocol WebSearchProvider {
    func search(_ terms:String) async throws -> [SourceLink]
}

struct CrossrefSearch:WebSearchProvider {
    func search(_ terms:String) async throws -> [SourceLink] {
        var parts=URLComponents(string:"https://api.crossref.org/works")!
        parts.queryItems=[URLQueryItem(name:"query.bibliographic",value:String(terms.prefix(120))),
                          URLQueryItem(name:"rows",value:"5")]
        let session=ModelTransport.session()
        defer {session.finishTasksAndInvalidate()}
        let (data,response)=try await session.data(for:URLRequest(url:parts.url!,timeoutInterval:15))
        guard (response as? HTTPURLResponse)?.statusCode==200,
              let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let message=root["message"] as? [String:Any],let items=message["items"] as? [[String:Any]]
        else {throw ReaderError("学术搜索不可用")}
        return items.compactMap { row in
            guard let title=(row["title"] as? [String])?.first,let doi=row["DOI"] as? String,
                  let url=URL(string:"https://doi.org/"+doi),url.host=="doi.org" else {return nil}
            let abstract=(row["abstract"] as? String ?? "").replacingOccurrences(of:"<[^>]+>",with:"",options:.regularExpression)
            let date=(row["published"] as? [String:Any])?["date-parts"] as? [[Int]]
            let year=date?.first?.first.map(String.init) ?? ""
            return SourceLink(document:doi,title:title+" "+year,page:0,excerpt:title+" "+year+" "+abstract.prefix(900),web:url,kind:"网络")
        }
    }
}

/// A bibliographic lookup needs an exact title and DOI. Bind these directly to provider records.
enum Bibliography {
    static func lookup(question:String,keywords:String,items:[SourceLink])->(String,[Int:SourceLink])? {
        guard ["标题","题名","DOI","文献列表"].contains(where:question.contains) else {return nil}
        let terms=Set(KnowledgeIndex.terms(keywords)).filter{$0.count>2}
        guard !terms.isEmpty else {return nil}
        var candidates=[(Int,SourceLink)]()
        for item in items where item.web != nil {
            let hits=terms.intersection(KnowledgeIndex.terms(item.title))
            if hits.count*2>=terms.count || hits.contains(where:{term in
                term.count>=4 && keywords.components(separatedBy:.whitespaces).contains(where:{$0.lowercased()==term && $0 != $0.lowercased()})
            }) {candidates.append((hits.count,item))}
        }
        guard !candidates.isEmpty else {return nil}
        candidates.sort{a,b in a.0==b.0 ? a.1.title.suffix(4)>b.1.title.suffix(4):a.0>b.0}
        var refs=[Int:SourceLink]()
        var text="Crossref · 相关文献\n仅列出本次返回的匹配记录，不能确认是全部最新成果。"
        for (_,item) in candidates.prefix(4) {
            let id=refs.count+1
            refs[id]=item
            text+="\n\n\(item.title) [\(id)]\nDOI \(item.document)"
        }
        return (text,refs)
    }
}
