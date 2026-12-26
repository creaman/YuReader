import Foundation

struct ReaderError:LocalizedError {
    let message:String
    init(_ s:String) { message = s }
    var errorDescription:String? { message }
}
enum Analysis { static func lines(_ page:PDFPage) -> [Line] { page.lines } }
struct Line {
    let string:String?
    func bounds(for page:PDFPage) -> CGRect { CGRect(x:20,y:50,width:30,height:10) }
}
enum Box { case cropBox }
struct PDFPage {
    let lines:[Line]
    func bounds(for box:Box) -> CGRect { CGRect(x:0,y:0,width:100,height:100) }
}
final class Client {
    let model = "test"
    var policy=ModelPolicy(provider:.custom,model:"test")
    let base = URL(string:"https://example.invalid")!
    let key = ""
    var visionProbe: VisionProbe?
    var calls = [String]()
    var limits = [Int]()
    var failures = Set<Int>()
    var responses = [Result<String,Error>]()
    private let queueLock=NSLock()
    var planResponse = #"{"papers":[],"keywords":"","dimensions":[]}"#
    var rows=[String:[Result<String,Error>]]()
    func send(_ prompt:String,image:Data? = nil,limit:Int,json:Bool = false) async throws -> String {
        if limit==480 && prompt.hasPrefix("规划论文检索") {return planResponse}
        if let visionProbe,let image { return try await visionProbe.answer(image) }
        let queued=queueLock.withLock { () -> Result<String,Error>? in
            calls.append(prompt)
            limits.append(limit)
            if limit==2600,let key=rows.keys.first(where:{prompt.contains($0)}),rows[key]?.isEmpty==false {
                return rows[key]?.removeFirst()
            }
            return responses.isEmpty ? nil:responses.removeFirst()
        }
        if let queued {return try queued.get()}
        if failures.remove(limit) != nil { throw OutputTruncated(limit:limit,used:limit) }
        if image != nil { return "图表" }
        if [3000,4000,5000].contains(limit) { return prompt.contains("TAIL") ? "P2 TAIL" : "P1 HEAD" }
        if prompt.contains("通读全文材料") {
            precondition(prompt.contains("TAIL") && prompt.contains("HEAD"))
            return #"{"title":"测试","overview":"综述","topics":[{"question":"对照","pages":[2,1]}]}"#
        }
        return "{}"
    }
}
actor VisionProbe {
    var active=0,peak=0,total=0
    func answer(_ image:Data) async throws -> String {
        active+=1
        total+=1
        peak=max(active,peak)
        defer {active-=1}
        try await Task.sleep(nanoseconds:image.first==0 ? 80_000_000:20_000_000)
        return #"{"items":[{"id":"F1","box":[0.1,0.2,0.9,0.5],"read":"图示"}]}"#
    }
}

@main struct ReadingTests {
    static func makeSearchFixtures(in directory:URL) async throws -> [ChatDocument] {
        var docs=[ChatDocument]()
        for id in ["a","b"] {
            let url=directory.appendingPathComponent(id+".sqlite")
            _ = try await KnowledgeIndex.prepare([ParsedPage(text:"论文检索 "+id)],identity:id,file:url,client:nil){_ in}
            docs.append(ChatDocument(id:id,title:id,file:url))
        }
        return docs
    }

    @MainActor static func main() async throws {
        for input in ["Bearer sentinel", "sk-sentinel", "api_key=sentinel", #"{"token":"sentinel"}"#, "https://example.org/sentinel?q=test"] {
            let message = Journal.sanitized("HTTP 401 "+input+"\n重试")
            precondition(!message.contains("sentinel") && !message.contains("\n") && message.contains("HTTP 401"))
        }
        print("PASS diagnostic URL and credential redaction, single-line events")
        try await ChatTests.run()
        do {
            let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer {try? FileManager.default.removeItem(at:root)}
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            let url=root.appendingPathComponent("index.sqlite")
            let pages=[ParsedPage(text:"The policy improves retrieval on the dataset."),ParsedPage(text:"学习率对照组 except for the learning rate."),ParsedPage(text:"retrieval retrieval retrieval")]
            let vectors:[[Float]]=[[1,0],[0,1],[-1,0]]
            let service=Client()
            let snapshot=KnowledgeIndex(identity:"v1",chunks:Evidence.split(pages),vectors:vectors,profile:service.vectorProfile)
            try KnowledgeStore.save(snapshot,to:url)
            let loaded=try await KnowledgeIndex.prepare(pages,identity:"v1",file:url,client:service){_ in}
            let reopened=KnowledgeIndex.load(url)!
            precondition(reopened.vectors==vectors && reopened.profile==service.vectorProfile)
            let store=try KnowledgeStore(url)
            let lexical=try store.matches("retrieval")
            precondition(lexical.first==2)
            let zh=try store.matches("学习率")
            precondition(zh==[1])
            let hits=loaded.search(query:"retrieval",vector:[1,0])
            precondition(hits.first?.chunk.page==0 && hits.count==2)
            precondition(loaded.search(query:"",vector:[0,1]).first?.chunk.page==1)
            precondition(loaded.search(query:"\"' OR *",vector:nil).isEmpty)
            print("PASS SQLite snapshot reuse, BM25, Chinese terms, float vectors and reciprocal rank fusion")
            let fact=PaperFact(category:"配置",subject:"实验组",condition:"对照",value:"特殊条件",page:2,quote:pages[1].text)
            let scores=Illustration(page:0,id:"T1",box:[0,0,1,1],read:"",rows:[
                ["Model","Train/Claimed Length","Bench/QA","Bench/AVG"],
                ["base","16K","23.17","18.20"],["aligned","64K","48.36","-"]])
            let breakdown=Illustration(page:1,id:"T2",box:[0,0,1,1],read:"",rows:[
                ["Model","Category","8k","64k","AVG"],["aligned","QA","80.8","28.6","54.7"]])
            let cells=Experiment.extract([scores,breakdown])
            precondition(cells.count==6 && cells.first?.dataset=="Bench" && cells.first?.metric=="QA")
            precondition(cells[4].evaluation=="64k" && cells[4].training.isEmpty && cells[4].value=="28.6")
            precondition(cells[4].metric=="QA" && cells[4].page==2 && cells[4].column==3)
            precondition(cells[5].evaluation.isEmpty && cells[5].metric=="AVG")
            let conflict=Experiment.conflicts("同64K，基座23.17，新模型48.36。",cells:cells)
            precondition(conflict.first?.text.contains("base [16K]")==true)
            precondition(Experiment.conflicts("23.17和54.7",cells:cells).isEmpty)
            precondition(Experiment.conflicts("23.17和48.36",cells:cells+[cells[0]]).isEmpty)
            try loaded.persist(.init(facts:[fact]),experiments:cells)
            precondition(KnowledgeIndex.load(url)?.experiments==cells)
            print("PASS experiment cells, metric and length axes, incompatible baselines, ambiguous scores and database round trip")

            let document=ChatDocument(id:"a",title:"A",file:url)
            let lookup=ChatRetrieval(query:"特殊条件",vector:nil,profile:nil,comparing:false)
            let sources=try lookup.candidates([document])
            precondition(sources.contains { $0.document=="a" && $0.kind=="事实" && $0.page==1 && $0.excerpt==fact.quote })
            precondition(FactAudit.scopeSources(pages).first?.page==2)
            precondition(!FactAudit.acceptsRevision("该任务未测",replacing:"不计入主表"))
            print("PASS chat fact retrieval, appendix evidence and unsupported negatives")
            let client=Client()
            var study=Study(pages:pages,index:loaded,client:client,embedder:nil,vision:nil,folder:root,image:{_ in Data()},report:{_ in},strict:false)
            let truncated = Client()
            truncated.responses = [.failure(OutputTruncated(limit:3600,used:3600)),
                                   .failure(OutputTruncated(limit:7696,used:7696)),
                                   .success(#"{"ok":true}"#)]
            let retryStudy = Study(pages:pages,index:loaded,client:truncated,embedder:nil,vision:nil,folder:root,image:{_ in Data()},report:{_ in},strict:false)
            let result:[String:Bool] = try await retryStudy.request("test",limit:3600) { $0["ok"] == true }
            precondition(result["ok"] == true && truncated.limits == [3600,7696,11792])
            truncated.policy=ModelPolicy(provider:.bailian,model:"qwen4-max",forStudy:true)
            truncated.responses=[.failure(OutputTruncated(limit:9496,used:9496)),.success(#"{"ok":true}"#)]
            let ok:[String:Bool]=try await retryStudy.request("test",limit:5400) { $0["ok"] == true }
            precondition(ok["ok"] == true && truncated.limits.suffix(2)==[5400,28672])
            print("PASS bounded structured response retries after truncation")
            var scoped=StudyArticle(sections:[.init(title:"范围",paras:["检索彼此独立。"],pages:[1])])
            let proof=[ParsedPage(text:"The steps are typically independent.")]
            func revise(_ after:String,_ page:Int){
                let e=Study.ScopeEdit(id:"0-0",before:"彼此独立",after:after,quote:"steps are typically independent",page:page)
                Study.applyScope(.init(edits:[e]),candidates:["0-0":"检索彼此独立。"],pages:proof,article:&scoped)
            }
            revise("通常彼此独立",2)
            revise("提高了10%",1)
            precondition(scoped.sections[0].paras==["检索彼此独立。"])
            revise("通常彼此独立",1)
            precondition(scoped.sections[0].paras==["检索通常彼此独立。"])
            scoped.lead="在所有条件下成立"
            let fix=Study.ScopeEdit(id:"lead",before:"所有条件下",after:"通常条件下",quote:"steps are typically independent",page:1)
            Study.applyScope(.init(edits:[fix]),candidates:["lead":scoped.lead!],pages:proof,article:&scoped)
            precondition(scoped.lead=="在通常条件下成立" && scoped.sections[0].paras==["检索通常彼此独立。"])
            let leadClient=Client()
            leadClient.responses=[.success(#"{"edits":[]}"#)]
            let leadStudy=Study(pages:proof,index:loaded,client:leadClient,embedder:nil,vision:nil,folder:root,image:{_ in Data()},report:{_ in},strict:false)
            let leadResult=try await leadStudy.reviewScope(scoped,quick:false,plan:Outline(title:"范围",overview:"范围",topics:[]),includeBody:false)
            precondition(leadResult.lead==scoped.lead && leadClient.calls.first?.contains("P1 The steps")==true)
            print("PASS scope correction rejects wrong pages and changed measurements")
            let cache=ReadingCache(root:root,document:"doc",vision:"vision",reader:"reader")
            func teaching(_ page:Int, _ detail:String)->TeachingPlan {
                TeachingPlan(question:"检索有何变化？",chain:[
                    .init(detail:"检索得到改善",page:1,quote:"policy improves retrieval"),
                    .init(detail:detail,page:page,quote:"学习率对照组 except for the learning rate")
                ],visual:"对照",boundary:"仅适用于该数据集")
            }
            precondition(teaching(2,"只调整学习率").grounded(in:pages))
            precondition(!teaching(1,"只调整学习率").grounded(in:pages))
            precondition(!teaching(0,"只调整学习率").grounded(in:pages))
            precondition(!teaching(2,"提升了 77.5%").grounded(in:pages))
            var sample=[Note(id:0,passages:[Passage(explanation:"正文",anchors:[Citation(page:0,quote:"已有",rect:nil,start:0,end:1)])],model:"test",topicCount:1,chapter:"测试",isQuick:true)]
            let example=teaching(2,"只调整学习率")
            example.attach(to:&sample){_,_ in nil}
            precondition(sample[0].passages[0].lessonRefs == nil)
            for _ in 0..<2 {example.attach(to:&sample){Citation(page:$0,quote:$1,rect:nil,start:0,end:1)}}
            precondition(sample[0].passages[0].lessonRefs == [1,2])
            let lessonHTML=ArticleHTML.render(sample,title:"测试",pages:3,translated:true){_,_ in nil}
            precondition(lessonHTML.contains("沿原文核对案例") && lessonHTML.contains("data-ref=\u{27}2\u{27}") && lessonHTML.contains("policy improves retrieval"))
            print("PASS teaching excerpt, page and number checks, stable citation indices")
            let lesson=Study.Story(scene:"移动书本",questions:["哪里","为何","如何","结果"],contrast:nil)
            let outline=Outline(title:"移动",overview:"位置变化",topics:(1...6).map { i in
                Outline.Topic(question:"提问\(i)",pages:[1],takeaway:"要点\(i)",briefSection:min(i,5),followUp:"追问\(i)")
            })
            let stored=ReadingGuide(id:UUID(),plan:outline,example:lesson,assets:[],facts:FactSheet(facts:[fact]))
            try Library.save(stored,to:cache.analysis.appendingPathComponent("guide.json"))
            let reused=try await study.understand(cache)
            precondition(reused.id==stored.id && reused.example.scene==lesson.scene && client.calls.isEmpty)
            precondition(reused.opening(firstParagraph:"开场的例子").contains(lesson.scene))
            precondition(reused.opening(firstParagraph:lesson.scene)==outline.overview)
            let quickTopics=(0..<5).flatMap{reused.pointers(quick:true,section:$0)}
            let deepTopics=outline.topics.indices.flatMap{reused.pointers(quick:false,section:$0)}
            precondition(quickTopics==deepTopics && Set(quickTopics.map(\.id)).count==6)
            precondition(quickTopics[5].followUp=="追问6" && quickTopics[5].pages==[1])
            print("PASS shared reading guide, section mapping and follow-up evidence without new model requests")
            let another=ReadingCache(root:root,document:"doc",vision:"vision",reader:"other")
            precondition(cache.figures==another.figures && cache.analysis != another.analysis)
            precondition(cache.figures != ReadingCache(root:root,document:"doc2",vision:"vision",reader:"reader").figures)
            precondition(cache.figures != ReadingCache(root:root,document:"doc",vision:"text",reader:"reader").figures)
            precondition(cache.retrieval(stored,index:"a") != cache.retrieval(stored,index:"b"))
            print("PASS document, image, reading and retrieval cache isolation")
            let local=try await study.ordered([hits],queries:["test"])
            precondition(client.calls.isEmpty && local[0].first?.page==0)
            let prefixed=#"{"sections":[{"title":"测试","paras":["要点"],"pages":["P2"],"rows":["r1",2]}]}"#
            let decoded=Study.decode(StudyArticle.self,from:Data(prefixed.utf8))
            precondition(decoded?.sections.first?.pages==[2] && decoded?.sections.first?.rows==[1,2])
            precondition(Study.decode(StudyArticle.self,from:Data(prefixed.replacingOccurrences(of:"P2",with:"invalid").utf8))==nil)
            print("PASS prefixed page and row decoding without inventing unknown identifiers")
            let original="总损失 L=λA+B，SFT学习率例外为2e-5。另有4组样本。"
            var math=StudyArticle(sections:[.init(title:"示例",paras:[original],pages:[1])])
            let edits=Study.Corrections(edits:[
                .init(id:"0-0",before:"L=λA+B",after:"L=A+λB"),
                .init(id:"0-0",before:"SFT学习率例外为2e-5",after:"β=0.1"),
                .init(id:"0-0",before:"另有4组样本。",after:"β=0.2"),
                .init(id:"0-0",before:"λA",after:"λC")])
            Study.patch(edits,allowed:["0-0":original],article:&math,formulaPage:2)
            precondition(math.sections[0].paras==[original] && math.sections[0].pages==[1])
            Study.patch(edits,allowed:["0-0":original],article:&math,formulaPage:2,proof:"L=A+λB")
            precondition(math.sections[0].paras==["总损失 L=A+λB，SFT学习率例外为2e-5。另有4组样本。"])
            precondition(math.sections[0].pages==[1,2])
            precondition(FactAudit.reviewClaims("五个上升") != FactAudit.reviewClaims("六个上升"))
            precondition(FactAudit.reviewClaims("2.5高于1.2") != FactAudit.reviewClaims("1.2高于2.5"))
            precondition(FactAudit.reviewClaims("提升2%") != FactAudit.reviewClaims("提升2个百分点"))
            let regression="两个设置都没有修订增益。"
            let extra="相对起点仍有提升。"
            precondition(!FactAudit.supportedDirection(regression,extra,evidence:[]))
            precondition(!FactAudit.supportedDirection(regression,"提高了，12→14",evidence:[.init(page:1,text:"12"),.init(page:2,text:"14")]))
            precondition(FactAudit.supportedDirection(regression,"提高了，12→14",evidence:[.init(page:1,text:"12 14")]))
            print("PASS comparison reversals require paired values in one source")
            let reward="Rj = RQA,j − Rfmt,j + λimg·Rimg,j"
            let incorrect=reward.replacingOccurrences(of:"−",with:"+")
            let proposal=Study.Corrections(edits:[
                .init(id:"0-0",before:reward,after:incorrect),
                .init(id:"0-0",before:"−",after:"+"),
                .init(id:"0-0",before:"85.62",after:"83.22"),
                .init(id:"0-0",before:"示例",after:"说明")])
            let draft="示例："+reward+"。起点85.62。"
            math.sections[0].paras=[draft]
            Study.patch(proposal,allowed:["0-0":draft],article:&math)
            precondition(math.sections[0].paras==["说明："+reward+"。起点85.62。"])
            precondition(!FactAudit.preservesEquations(reward,incorrect,proof:reward))
            precondition(!FactAudit.preservesEquations(reward,incorrect,proof:reward+"\n"+incorrect))
            precondition(FactAudit.preservesEquations(incorrect,reward,proof:reward))
            print("PASS reject unsupported sign, equation and baseline edits while keeping independent corrections")
            let duplicate="λA 与 λA"
            math.sections[0].paras=[duplicate]
            Study.patch(edits,allowed:["0-0":duplicate],article:&math,formulaPage:3)
            precondition(math.sections[0].paras==[duplicate] && math.sections[0].pages==[1,2])
            let layered=ArticleHTML.layered("结论\n公式：λ<1\n实验对照\n反例与局限")
            precondition(layered.contains("class='conclusion'") && layered.contains("λ&lt;1") && layered.components(separatedBy:"class='reasoning'").count==4)
            print("PASS formula patches preserve training exceptions, reject ambiguous or overlapping edits and render escaped detail groups")
            // Keep this length-only fixture free of numerals, including Chinese digits.
            let prose=String(repeating:"这是简短的说明。",count:900)
            for text in ["短文",prose] {
                let draft=StudyArticle(sections:[.init(title:"概述",paras:[text],pages:[1])])
                let reviewed=try await study.review(draft,quick:true,assets:[])
                precondition(reviewed.sections.first?.paras==[text] && client.calls.isEmpty)
            }
            print("PASS elastic article length avoids model calls for padding or compression")
            study.rerank=true
            client.responses=[.success(#"{"ranks":[[1,1]]}"#),.success(#"{"ranks":[[1,0]]}"#)]
            let fallback=try await study.ordered([hits],queries:["test"])
            let sorted=try await study.ordered([hits],queries:["test"])
            precondition(fallback[0].first?.page==0 && sorted[0].first?.page==2)
            print("PASS optional semantic reranking, invalid permutation fallback and valid ordering")
        }
        do {
            let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at:temp) }
            let client=Client(),probe=VisionProbe()
            client.visionProbe=probe
            let pages=Array(repeating:ParsedPage(text:"Figure 1. Test"),count:4)
            let study=Study(pages:pages,index:KnowledgeIndex(identity:"demo",chunks:[],vectors:[]),
                client:client,embedder:nil,vision:client,folder:temp,image:{Data([UInt8($0)])},report:{_ in},strict:false)
            let assets=try await study.inventory()
            let reused=try await study.inventory()
            let peak=await probe.peak,total=await probe.total
            precondition(peak==2 && total==4 && assets.map(\.page)==[0,1,2,3] && reused==assets)
            let table=Illustration(page:0,id:"T1",box:[0,0,1,1],read:"",rows:[["Model","Score"],["base","2.30"]])
            let input=StudyArticle(sections:[.init(title:"比较",paras:["基线2.31。移除损失后效果下降。另一个模型3.00。总分4.00。"],pages:[1])])
            client.responses=[.success(#"{"changes":{"0-0-0":"基线2.30。","0-0-2":"资料未给出。","0-0-3":"总分4.01。"}}"#)]
            let fixed=try await study.finalize(input,quick:true,plan:Outline(title:"",overview:"",topics:[]),assets:[table])
            precondition(fixed.sections[0].paras==["基线2.30。移除损失后效果下降。另一个模型3.00。总分4.00。"])
            precondition(!client.calls[0].contains("移除损失后效果下降"))
            print("PASS bounded vision requests, stable order, checkpoint reuse and narrow table corrections")
            let docs=try await makeSearchFixtures(in:temp)
            let search=ChatRetrieval(query:"论文检索",vector:nil,profile:nil,comparing:false)
            let all=try search.candidates(docs)
            let single=try search.candidates([docs[0]])
            let empty=try search.candidates([])
            precondition(Set(all.map(\.document))==["a","b"] && single.map(\.document)==["a"] && empty.isEmpty)
            print("PASS chat retrieval with multiple, restricted and empty document sets")
            precondition(TableReview.warnings([["name","A","B","Avg"],["model","3","5","4"]]).isEmpty)
            precondition(TableReview.warnings([["name","A","B","Avg"],["model","3","5","9"]]).count==1)
        }
        do {
            let policy=ModelPolicy(provider:.bailian,model:"glm-5.3")
            precondition(policy.timeout==240 && policy.reserve==8192)
            precondition(ModelPolicy(provider:.bailian,model:"qwen4-max").tokenLimitKey=="max_completion_tokens")
            let rows=[["Name","A/AVG.","A/QA","B/AVG."],["base","66.4","1","5"],["next","65.62","3","8"]]
            for axis in ["数据集","Data set","Task","Metrics"] {
                precondition(EvidenceAudit.differences([[axis,"Score"],["X","70"],["Y","90"]],ids:[1,2],columns:[1]).isEmpty)
            }
            precondition(EvidenceAudit.columns(["B/AVG","A/AVG."],header:rows[0])==[3,1])
            precondition(EvidenceAudit.columns(["AVG"],header:rows[0]).isEmpty)
            precondition(EvidenceAudit.columns(["X"],header:["id","X","X"]).isEmpty)
            precondition(EvidenceAudit.differences(rows,ids:[1,2],columns:[1,3])==["A/AVG. 相对 r1 的差值为 r2 -0.78","B/AVG. 相对 r1 的差值为 r2 +3"])
            precondition(EvidenceAudit.direction("86.06低于84.68，65.62高于66.40")=="86.06高于84.68，65.62低于66.40")
            precondition(EvidenceAudit.direction("2.0低于3.0，1.0高于2.0%")=="2.0低于3.0，1.0高于2.0%")
            let axis=["name","group","64K"]
            let group=[["a","all","2"],["b","all","3"]]
            precondition(EvidenceAudit.columns(["all/64k"],header:axis,selected:group)==[2])
            precondition(EvidenceAudit.columns(["all/64k"],header:axis,selected:group+[["c","part","4"]]).isEmpty)
            let quote="Automatic reading needs a unique source phrase here"
            let texts=["intro",EvidenceAudit.clean(quote)]
            precondition(EvidenceAudit.resolve(quote,preferred:[1],texts:texts)?.0==2)
            precondition(EvidenceAudit.resolve(quote+" modified",preferred:[1],texts:texts)?.1==quote)
            precondition(EvidenceAudit.resolve(quote,preferred:[1],texts:texts+[texts[1]])==nil)
            let asset=Illustration(page:0,id:"T1",box:[0,0,1,1],read:"test",rows:rows)
            var part=StudyArticle.Section(title:"分组",paras:["86.06低于84.68"],pages:[1],quote:quote,asset:"P1-T1",rows:[1,2],metrics:["A/AVG."],cols:[2])
            let paper=[ParsedPage(text:"66.4 65.62"),ParsedPage(text:quote)]
            func notes(_ p:StudyArticle.Section)->Passage {
                let article=EvidenceAudit.bind(StudyArticle(sections:[p]),pages:paper,assets:[asset])
                return article.notes(model:"test",assets:[asset],pages:paper,quick:false){_,_ in nil}[0].passages[0]
            }
            let checked=notes(part)
            precondition(checked.table?[1][1]=="66.4" && checked.caption?.contains("-0.78")==true)
            precondition(checked.anchors?.first?.page==1)
            part.metrics=["AVG"]
            precondition(notes(part).table==nil && notes(part).illustrations==[asset])
            part.rows=[1,999]
            precondition(notes(part).table==nil)
            print("PASS model policy, metric binding, delta, numeric direction, quote repair and ambiguity fallback")
        }
        do {
            let evidence=[
                FactAudit.Source(page:4,text:"C′ = βDKL[πθ(y ∣xL) ∣∣πS(y ∣xS)]."),
                FactAudit.Source(page:5,text:"We collect 45K, 16K, 2.5K multi-turn samples of 128K, 256K, and 512K tokens.")
            ]
            precondition(!FactAudit.supportsScope("对每段生成4个问题",proof:"4 instructions per document"))
            precondition(FactAudit.supportsScope("对每篇文档生成4条指令",proof:"4 instructions per document"))
            precondition(FactAudit.supplement([ParsedPage(text:"8×A800 with sequence parallelism")],body:"资料未给出硬件").first?.page==1)
            let sources=FactAudit.sources(evidence.map{ParsedPage(text:$0.text)})
            precondition(sources.contains{$0.page==1} && sources.contains{$0.page==2})
            let table=Illustration(page:1,id:"T1",box:[0,0,1,1],read:"",rows:[["Model","A/QA","A/VT"],["one","45.30","80.09"],["two","59.4","89.71"]])
            let example="QA 45.30→59.40而VT下降"
            precondition(FactAudit.trend(example,assets:[table]).0=="QA 45.30→59.40而VT上升（80.09→89.71）")
            precondition(FactAudit.trend(example,assets:[table,table]).1==nil)
            let wrong="参考端πθ(y|xS)"
            let sentence="样本数未给出"
            let original=StudyArticle(sections:[.init(title:"原理",paras:[wrong,sentence,"重复的文字","重复的文字"],pages:[2])])
            func check(_ before:String,_ after:String,_ refs:[String])->StudyArticle.Section {
                FactAudit.apply(.init(edits:[.init(before:before,after:after,sources:refs)]),to:original,sources:evidence).sections[0]
            }
            precondition(check(wrong,"参考端πS(y|xS)",["E0"]).pages==[2,4])
            precondition(check(wrong,"参考端πS(y|xL)",["E0"]).paras[0]==wrong)
            precondition(check(wrong,"参考端πS(y|xS)",["E1"]).paras[0]==wrong)
            precondition(check(sentence,"训练样本数45K、16K、2.5K",["E1"]).pages==[2,5])
            precondition(check(sentence,"训练样本数45M",["E1"]).paras[1]==sentence)
            precondition(check(sentence,"训练样本数45K",["E2"]).paras[1]==sentence)
            precondition(check("重复的文字","不应修改",["E0"]).paras==original.sections[0].paras)
            let mixed="模型提升1.56。移除损失项后性能下降！\n新数据"
            precondition(FactAudit.sentences(mixed)==["模型提升1.56。","移除损失项后性能下降！","\n","新数据"])
            precondition(!FactAudit.acceptsRevision("其他消融细节资料未给出，不作断言。",replacing:mixed))
            precondition(FactAudit.acceptsRevision("训练共45K条",replacing:"资料未给出"))
            precondition(check(wrong,"论文未明确提供参考端",["E0"]).paras[0]==wrong)
            precondition(FactAudit.supplement([ParsedPage(text:"Impact of auxiliary loss. Removing the loss hurts results.")],body:mixed).first?.page==1)
            print("PASS scoped table sentences, incomplete review evidence and ablation recovery")
            precondition(FactAudit.sources([ParsedPage(text:"Short abstract")]).isEmpty)
            print("PASS evidence extraction, equation roles, sample units, source IDs, ambiguous edits and page attachment")
        }
        do {
            let sizes=FactSheet.sampleGroups([ParsedPage(text:"We collect 3K, 2K, 1.5K samples of 4K, 8K, and 16K tokens for Example-2B, and 5K samples of 32K tokens for Example-4B.")])
            precondition(sizes.count==2 && sizes.first?.value.contains("16K 词元对应 1.5K 条")==true)
            precondition(sizes.last?.subject=="Example-4B" && sizes.last?.page==1)
            precondition(FactSheet.sampleGroups([ParsedPage(text:"We collect 3K, 2K samples of 4K tokens for Example-2B.")]).isEmpty)
            precondition(FactSheet.sampleGroups([ParsedPage(text:"We collect 3,000 samples of 4,000 tokens for Example-2B.")]).isEmpty)
            let quote="We collected 16K samples for the 256K model."
            func row(_ value:String,page:Int=1)->PaperFact {
                PaperFact(category:"训练",subject:"A < B",condition:"256K",value:value,page:page,quote:quote)
            }
            let pages=[ParsedPage(text:"Abstract"),ParsedPage(text:quote)]
            let sources=FactSheet.excerpts(pages)
            guard let pos=sources.firstIndex(where:{$0.text.contains(quote)}) else {fatalError("Missing sample source")}
            let claims=[pos+1,0,999].map{FactSheet.Claim(category:"训练",subject:"Model",condition:"256K",value:"16K",source:$0)}
            let mapped=FactSheet.resolve(claims,sources:sources,pages:pages)
            precondition(mapped.facts.count==1 && mapped.facts.first?.quote==quote && mapped.facts.first?.page==2)
            let sheet=FactSheet(facts:[row("16K"),row("16K"),row("16M"),row("3K")]).grounded(in:pages)
            precondition(sheet.facts.count==1 && sheet.facts[0].page==2)
            precondition(FactSheet(facts:[row("16K")]).grounded(in:pages+[pages[1]]).facts.isEmpty)
            let math=PaperFact(category:"公式",subject:"约束",condition:"",value:"πθ(y|xS)",page:1,quote:"Reference model πS(y ∣xS)")
            precondition(FactSheet(facts:[math]).grounded(in:[ParsedPage(text:math.quote)]).facts.isEmpty)
            let article=StudyArticle(facts:sheet,sections:[.init(title:"标题",paras:["正文"],pages:[1])])
            let notes=article.notes(model:"test",assets:[],pages:pages,quick:true){_,_ in nil}
            let saved=try JSONDecoder().decode([Note].self,from:JSONEncoder().encode(notes))
            let html=ArticleHTML.render(saved,title:"测试",pages:2,translated:true){_,_ in nil}
            precondition(html.contains("A &lt; B") && html.contains("关键事实与原文") && html.contains("data-page='1' data-ref='1'"))
            precondition(saved[0].passages[0].factRows?.first?.fact==sheet.facts.first)
            print("PASS prewriting facts, unit filtering, symbol checks, quote relocation, persistence and source links")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        do {
            let source=ParsedPage(text:"Original\nF = score − penalty + bonus,\n(3)")
            let expression="解释 F = score + penalty + bonus。"
            precondition(StudyArticle.sourceEquation(expression,pages:[source],candidates:[0])?.1=="F = score − penalty + bonus")
            precondition(StudyArticle.sourceEquation(expression,pages:[source,source],candidates:[0,1])==nil)
            precondition(StudyArticle.sourceEquation(expression,pages:[source],candidates:[-1,2])==nil)
            print("PASS display unique source equation without changing model text")
            precondition(Study.Story.verified("0.05 × 2",answer:"0.10"))
            precondition(!Study.Story.verified("0.05 × 2",answer:"0.2"))
            precondition(Study.Story.verified("10−0.1",answer:"9.90"))
            precondition(!Study.Story.verified("4/0",answer:"0"))
            precondition(!Study.Story.verified("1/3",answer:"0.33"))
            precondition(!Study.Story.verified("2*3+4",answer:"10"))
            var numeric=Study.Story.Contrast(question:"新值？",answer:"9.9",essential:"减去更新",alternative:"10",incidental:"颜色",changed:"更新被取消",unchanged:"颜色无关")
            precondition(numeric.demo==nil)
            numeric.fullExpression="10-0.1"
            numeric.alternativeExpression="10-0"
            precondition(numeric.demo != nil)
            numeric.fullExpression="10-0.2"
            precondition(numeric.demo==nil)
            print("PASS exact arithmetic and rejection of unverified numeric contrasts")
            let pair=Study.Story.Contrast(question:"放在哪？",answer:"书桌",essential:"移至书桌",alternative:"原处",incidental:"记录颜色",changed:"位置改变",unchanged:"颜色无关")
            precondition(pair.demo?.items.count==2 && pair.demo?.items[0].without=="原处")
            precondition(pair.demo?.items[1].without==pair.answer)
            precondition(Study.Story.Contrast(question:"?",answer:"A",essential:"x",alternative:"A",incidental:"y",changed:"a",unchanged:"b").demo==nil)
            print("PASS single-question demonstration with one changed and one unchanged outcome")
            let demo=ReadingDemo(prompt:"<问题>",full:"完整",items:[
                .init(label:"甲",without:"缺失",reason:"必要"),
                .init(label:"乙",without:"完整",reason:"可选")])
            precondition(demo.valid && ArticleHTML.demo(demo).contains("&lt;问题&gt;"))
            precondition(!ReadingDemo(prompt:"?",full:"是",items:[]).valid)
            let pages=[ParsedPage(text:"Initialization by warmup."),ParsedPage(text:"Matched continuation keeps training Stage B under the initial rule.")]
            let evidence=FactAudit.startingPoints(pages)
            precondition(evidence.count==1 && evidence[0].page==2 && evidence[0].text.contains("Stage B"))
            let table=ParsedPage(text:"Initial\n42.30\nBudget continuation\n51.45\nWarmup (B2)\n53.55\nTable 4")
            let rule=ParsedPage(text:"Budget continuation keeps training B2 under a fixed rule.")
            let baseline=FactAudit.continuation([rule,table])
            precondition(baseline?.start=="53.55" && baseline?.summary.contains("-2.1")==true)
            precondition(FactAudit.continuation([rule,table,table])==nil)
            let section=StudyArticle.Section(title:"如何判断",demo:demo,paras:["猜一猜","解释"],pages:[1])
            let article=StudyArticle(sections:[section])
            for quick in [true,false] {
                let notes=article.notes(model:"test",assets:[],pages:pages,quick:quick){_,_ in nil}
                let html=ArticleHTML.render(notes,title:"",pages:2,translated:false){_,_ in nil}
                precondition(html.contains("class='trial'")==quick)
            }
            print("PASS story example, escaping, quick-only demo and continuation source page")
        }
        do {
            let page="Table 2. Separate training sets. A 71.0 72.1 73.4 +1.3 B 80.2 83.1 82.8 −0.3. Restoring data adds 32.6 judge points on Tasks."
            let pages=[ParsedPage(text:page)]
            func asset(_ change:String)->Illustration {
                Illustration(page:0,id:"T2",box:[0,0,1,1],read:"",rows:[
                    ["Dataset","Base","Warm","Final","Change"],
                    ["A","71.0","72.1","73.4","+1.3"],
                    ["B","80.2","83.1","82.8",change]])
            }
            let good=asset("−0.3")
            precondition(TableReview.comparison(good,pageText:page))
            precondition(!TableReview.comparison(asset("+0.3"),pageText:page))
            precondition(!TableReview.comparison(good,pageText:"71.0 72.1 73.4"))
            let rows=FactAudit.comparisonSources([good],pages:pages,body:"只有 A 上涨，B 没列，A 为 73.4")
            precondition(rows.first?.text.contains("Final=73.4")==true && rows.first?.text.contains("r2 B")==true)
            precondition(FactAudit.numericEvidence(pages,body:"Tasks 增加了 23.6 分").first?.text.contains("32.6")==true)
            precondition(ArticleHTML.differenceWarnings("由 56.25 到 58.75 的 +3.80").count==1)
            precondition(ArticleHTML.differenceWarnings("36.7→33.6（−3.1），10.0至11.0的+10.0%").isEmpty)
            print("PASS scoped rows, counterevidence, source values and baseline arithmetic")
        }
        do {
            let source="The average score was 75 percent in our experiment"
            let cue=ReadingCue(label:"75%",detail:"得分",page:1,quote:source)
            let bad=ReadingCue(label:"99%",detail:"误报",page:2,quote:source)
            let section=StudyArticle.Section(title:"结果",links:[cue],paras:["<得分>75%"],pages:[1])
            let article=StudyArticle(highlights:[cue,bad],sections:[section])
            let notes=article.notes(model:"test",assets:[],pages:[ParsedPage(text:"intro"),ParsedPage(text:source)],quick:true){_,_ in nil}
            let body=ArticleHTML.render(notes,title:"",pages:2,translated:false){_,_ in nil}
            precondition(body.contains("source ink' data-page='1'") && body.contains("&lt;得分&gt;"))
            precondition(body.contains("source tile") && !body.contains("99%"))
        }
        let pages = [ParsedPage(text:"HEAD First finding " + String(repeating:"文",count:21000)),
                     ParsedPage(text:"Second result TAIL")]
        let client = Client()
        _ = try await Analysis.plan(pages,client:client,folder:folder)
        let count = client.calls.count
        _ = try await Analysis.plan(pages,client:client,folder:folder)
        precondition(client.calls.count == count)
        let retry = Client()
        retry.failures = [3000,3200]
        let fixture = pages
        let output = folder.appendingPathComponent("truncated")
        let recovered = try await Analysis.plan(fixture,client:retry,folder:output)
        precondition(recovered.valid(fixture.count) && retry.limits.contains(4000) && retry.limits.suffix(2) == [3200,6000])
        print("PASS split digest and retry outline",fixture.count,"pages",retry.limits)
        let before = retry.calls.count
        _ = try await Analysis.plan(fixture,client:retry,folder:output)
        precondition(retry.calls.count == before)
        retry.failures = [6000]
        _ = try await Analysis.visionSummary(Data(),page:1,client:retry)
        precondition(retry.limits.suffix(2) == [6000,4800])
        retry.failures = [3000]
        _ = try await Analysis.digest(["P1 only"],key:"single",client:retry,folder:output)
        precondition(retry.limits.suffix(2) == [3000,5000])
        let interrupted = Client()
        interrupted.failures = [3000,4000,5000]
        do {
            _ = try await Analysis.digest(["P1 a","P2 b"],key:"resume",client:interrupted,folder:output)
            fatalError()
        } catch is OutputTruncated {}
        let next = Client()
        _ = try await Analysis.digest(["P1 a","P2 b"],key:"resume",client:next,folder:output)
        precondition(next.limits == [4000,4000])
        precondition(ArticleHTML.paragraphs("a<b\n&") == "<p>a&lt;b</p><p>&amp;</p>")
        print("PASS single fragment retry, vision retry, checkpoint after split")
        print("PASS long-paper planning, cache and HTML escaping")
    }
}
