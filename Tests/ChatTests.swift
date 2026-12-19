import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class Probe: WebSearchProvider {
    var calls=[String]()
    func search(_ terms:String) async throws -> [SourceLink] {
        calls.append(terms)
        throw ReaderError("offline")
    }
}

enum ChatTests {
    static func run() async throws {
        do {
            let a=ReadingPointer(id:"a",question:"应用什么方法？",followUp:"方法如何训练？",pages:[1])
            let b=ReadingPointer(id:"b",question:"实验结论是什么？",followUp:"消融实验的对照组是什么？",pages:[8])
            func note(_ id:Int,_ quick:Bool,_ topics:[ReadingPointer])->Note {
                Note(id:id,passages:[],model:"",topicCount:quick ? 1:2,chapter:"研究设计",isQuick:quick,topics:topics)
            }
            let quick=[note(0,true,[a,b])],deep=[note(0,false,[a]),note(1,false,[b])]
            precondition(ReadingContext.destinations(quick[0],in:deep)==[0,1])
            precondition(ReadingContext.destinations(deep[1],in:quick)==[0])
            precondition(ReadingContext.destinations(quick[0],in:[deep[0]]).isEmpty)
            precondition(ReadingContext.destinations(note(0,true,[]),in:deep).isEmpty)
            print("PASS one-to-many and reverse reading routes, incomplete or unrelated guides")
            let focus=ReadingContext(document:"doc",note:deep[0])
            var chat=Conversation(range:.current,ids:["doc"])
            precondition(focus.applies(to:chat))
            precondition(!focus.applies(to:.init(range:.library,ids:[])))
            precondition(!focus.applies(to:.init(range:.current,ids:["different"])))
            let starter=ReadingContext.suggestions(thread:chat,context:focus,notes:deep)
            precondition(starter.first==a.followUp)
            let ref=SourceLink(document:"doc",title:"论文",page:7,excerpt:"对照组")
            chat.turns.append(.init(question:a.followUp,answer:"消融实验报告对照组的结果",sources:[1:ref],reading:focus))
            let saved=try JSONDecoder().decode(Conversation.self,from:JSONEncoder().encode(chat))
            precondition(saved.turns.first?.reading==focus)
            let follow=ReadingContext.suggestions(thread:saved,context:focus,notes:deep,limit:2)
            precondition(follow.first==b.followUp && follow.count==2 && !follow.contains(a.followUp))
            let next=ReadingContext.resolve(follow[0],thread:saved,notes:deep,active:focus)
            precondition(next?.topics==[b] && next?.document=="doc")
            precondition(ReadingContext.resolve(follow[0],thread:.init(range:.library,ids:[]),notes:deep,active:focus)==nil)
            print("PASS context persistence, document boundaries and ranked follow-ups without repeats")
        }
        let plan=QuestionPlan(papers:[0,2,2,99],keywords:"",dimensions:["  "," 方法 "])
        precondition(plan.axes==["方法"])
        precondition(AnswerRequirements("对象以及数值、单位",library:false).topics.count==3)
        let a=SourceLink(document:"a",title:"A",page:0,excerpt:"The measured rate is 0.01 for the baseline.")
        let method=SourceLink(document:"method",title:"AlphaNet",page:0,excerpt:"We present AlphaNet for efficient long context training with sparse attention.")
        let venue="Published as a conference paper at EXAMPLE 2024"
        let sampleDoc=ChatDocument(id:"study",title:"Study",file:URL(fileURLWithPath:"unused"),
                                   pages:[ParsedPage(text:venue+"\nTitle")])
        precondition(plan.targets([sampleDoc,sampleDoc],minimum:1).count==2)
        let validPlan=QuestionPlan(papers:[1],keywords:"",dimensions:[])
        precondition(validPlan.targets([sampleDoc,sampleDoc],minimum:1).count==1)
        precondition(plan.targets([sampleDoc,sampleDoc],minimum:2).count==2)
        precondition(ChatEngine.publication("EXAMPLE 是哪年？",document:sampleDoc)?.excerpt==venue)
        precondition(ChatEngine.publication("训练用了几个 GPU？",document:sampleDoc)==nil)
        precondition(ChatEngine.publicationAnswer("EXAMPLE 哪年？",statement:venue)=="EXAMPLE 2024 [1]")
        precondition(ChatEngine.publicationAnswer("OTHER 哪年？",statement:venue)==nil)
        let firstClaim="每轮训练由短上下文模型生成偏好数据，上一轮训练所得模型充当下一轮的参考模型。[1]"
        let sameClaim="短上下文模型负责生成偏好数据，上一轮训练所得模型充当下一轮的参考模型。[1]"
        precondition(ChatEngine.duplicateClaim(firstClaim,firstClaim.replacingOccurrences(of:"训练所得",with:"训练得到的")))
        precondition(!ChatEngine.duplicateClaim(firstClaim,firstClaim.replacingOccurrences(of:"充当",with:"不充当")))
        precondition(!ChatEngine.duplicateClaim(firstClaim+" 12%",firstClaim+" 13%"))
        let repeatClaim=ChatEngine.mergeRepair((sameClaim,[1:method]),(sameClaim.replacingOccurrences(of:"负责",with:"用于"),[1:method]),links:[method])
        precondition(repeatClaim.0==sameClaim)
        print("PASS publication evidence, duplicate repair guards and comparison quote validation")
        let survey=SourceLink(document:"survey",title:"BenchSuite",page:1,excerpt:"We measure the performance of classification systems on bilingual tasks.")
        let pool=[survey,method]
        let mistaken="AlphaNet 用于训练[1]\n<<<\n1|We present AlphaNet for efficient long context training"
        precondition(!ChatEngine.verify(mistaken,links:pool).2.isEmpty)
        let corrected=ChatEngine.bound(mistaken,links:pool)
        let verified=ChatEngine.verify(corrected,links:pool)
        precondition(verified.2.isEmpty && verified.1[2]?.document=="method" && verified.1[1]==nil)
        let ambiguous=ChatEngine.bound(mistaken,links:pool+[method])
        precondition(ambiguous.contains("[1]") && !ChatEngine.verify(ambiguous,links:pool+[method]).2.isEmpty)
        let merged=ChatEngine.mergeRepair(("BenchSuite 评测[1]",[1:survey]),("AlphaNet 训练[2]",[2:method]),links:pool)
        precondition(merged.0=="BenchSuite 评测[1]\nAlphaNet 训练[2]" && merged.1.count==2)
        let rejected=ChatEngine.mergeRepair(merged,("无依据 99%[2]",[2:method]),links:pool)
        precondition(rejected.0==merged.0 && rejected.1==merged.1)
        print("PASS unique quote rebinding, source attribution and local claim repair")
        let needs=AnswerRequirements("找出两种方法；比较训练用途",library:true)
        precondition(needs.topics.count==2 && needs.paperCount==2)
        precondition(needs.missing("方法[1]",refs:[1:a]) != nil)
        precondition(needs.missing("方法[1]\n<<<\n?|training data",refs:[1:a])=="training data")
        precondition(AnswerRequirements("两个参数",library:false).paperCount==1)
        let proof="We evaluate several approaches in the main experiment. "+String(repeating:"Background details. ",count:10)+"The final learning rate was 0.001 in our experiment."
        let link=SourceLink(document:"a",title:"A",page:0,excerpt:proof)
        let precise=QuoteAnchor.focus(link,claim:"学习率 0.001[1]",quote:"We evaluate several approaches")
        precondition(precise.excerpt.contains("0.001") && precise.excerpt.count<proof.count)
        let spans=ParagraphMap(digest:"test",pages:[[
            .init(original:"The first method uses",translated:"第一种方法采用",source:[0.1,0.2,0.8,0.3],target:[0.1,0.2,0.8,0.3]),
            .init(original:"a new learning objective.",translated:"全新的学习目标。",source:[0.1,0.31,0.8,0.42],target:[0.1,0.31,0.8,0.42])
        ]])
        let scanned=ParagraphMap(digest:"s",pages:[[]],scan:[.init(lines:[
            OCRLine(text:"The measurement was reported",rect:[0.12,0.25,0.72,0.02])],
            blocks:[OCRLine(text:"这是一条完全不同的引文",rect:[0.1,0.1,0.75,0.02]),
                    OCRLine(text:"论文报告了测量结果",rect:[0.1,0.24,0.75,0.05])])])
        precondition(scanned.resolve("The measurement was reported",page:0)?.quote=="论文报告了测量结果")
        precondition(ClaimCheck.issues("直径 38 ± 2 微角秒","38 ± 2 μas").isEmpty)
        precondition(!ClaimCheck.issues("直径 38 ± 2 微角秒","38 ± 2 GHz").isEmpty)
        let noisy="The first method uses OCR a new learning objective"
        precondition(spans.resolve(noisy,page:0)?.quote?.contains("全新的")==true)
        precondition(spans.resolve("first method uses a new learning objective",page:0)?.quote?.contains("全新的")==true)
        precondition(ChatEngine.verify("比率 0.01【１，２】",links:[a,a]).1.count==2)
        precondition(ChatEngine.verify("原文未披露。",links:[a]).2.isEmpty)
        precondition(!ChatEngine.verify("证据不足，却有 43 个样本",links:[a]).2.isEmpty)
        precondition(!ChatEngine.verify("0.05\n基线[1]",links:[a]).2.isEmpty)
        let kept=ChatEngine.validLines("基线 0.01[1]\n结果 0.42[2]\n<<<\n1|The measured rate is 0.01",links:[a,a])
        precondition(kept?.0=="基线 0.01[1]" && kept?.1.count==1)
        precondition(ClaimCheck.issues("5×10⁻⁷ 与 12\\%","5e-7 and 12%").isEmpty)
        let scheduler=ModelScheduler(),service=URL(string:"https://example.org")!
        var retries=0
        let start=Date()
        let (count,_)=try await scheduler.request(service) {
            retries+=1
            return (retries,HTTPURLResponse(url:service,statusCode:retries==1 ? 429:200,httpVersion:nil,headerFields:["Retry-After":"1"])!)
        }
        precondition(count==2 && Date().timeIntervalSince(start)>=1)
        let queued=Task {
            try await scheduler.request(service) {
                (0,HTTPURLResponse(url:service,statusCode:200,httpVersion:nil,headerFields:nil)!)
            }
        }
        queued.cancel()
        do {_ = try await queued.value;preconditionFailure("cancelled request started")} catch is CancellationError {}
        let gate=PriorityGate()
        func launch(_ id:Int,interactive:Bool=false)->Task<Int,Error> {
            Task {
                try await ModelScheduler.$interactive.withValue(interactive) {
                    let (value,_)=try await scheduler.request(service) {
                        try await gate.enter(id)
                        return (id,HTTPURLResponse(url:service,statusCode:200,httpVersion:nil,headerFields:nil)!)
                    }
                    return value
                }
            }
        }
        let first=launch(1),second=launch(2)
        try await gate.waitForBackground()
        let third=launch(3)
        try await Task.sleep(nanoseconds:180_000_000)
        let question=launch(4,interactive:true)
        for job in [first,second,third,question] {_ = try await job.value}
        let order=await gate.order
        precondition(order.suffix(2)==[4,3])
        let audit=ChatEngine.SupportReview(unsupported:[2,2,0,9],missing:["单位"])
        precondition(audit.feedback(for:["甲","乙"])=="单位；引文不能完整证明第2行 乙")
        precondition(ChatEngine.SupportReview(unsupported:[],missing:[]).feedback(for:["甲"])==nil)
        precondition(!ChatEngine.verify("无据结论\n学习率 0.01[1]",links:[a]).2.isEmpty)
        precondition(ClaimCheck.issues("质量 24 太阳质量","mass 24 M⊙").isEmpty)
        precondition(!ClaimCheck.issues("2 Hz 和 8 kHz","2 kHz and 8 Hz").isEmpty)
        precondition(ClaimCheck.issues("2 千赫兹","2 kHz").isEmpty)
        precondition(!ChatEngine.needsReview("数值多少",answer:"结果 0.01[1]",refs:[1:a]))
        precondition(ChatEngine.needsReview("公式如何推导",answer:"结果 0.01[1]",refs:[1:a]))
        precondition(ClaimCheck.issues("频率 108 Hz","108 ± 3 Hz").isEmpty)
        precondition(!ClaimCheck.issues("频率 108 Hz","108 ± 3 kHz").isEmpty)
        let split=ChatEngine.validLines("学习率 0.01[1]；无依据 45[1]",links:[a])
        precondition(split?.0=="学习率 0.01[1]")
        var long=a
        long.excerpt=String(repeating:"background details ",count:16)+"reported rate 0.01 and methodology for replication"
        let target=QuoteAnchor.anchored(long,claim:"学习率 0.01[1]")
        precondition(target.excerpt==long.excerpt && target.navigationQuote.count<=145 && target.navigationQuote.contains("0.01"))
        let example="Mass estimate 72þ9\n−2M⊙and distance 123 ± 7 Mpc."
        let facts=MeasurementFact.extract(example,source:3)
        precondition(facts.count==2 && facts[0].value=="72" && facts[0].upper=="9" && facts[0].lower=="2")
        precondition(facts[0].parameter=="Mass estimate" && facts[0].source==3 && example.contains(facts[0].original))
        precondition(facts[1].upper=="7" && facts[1].lower=="7" && facts[1].unit=="Mpc")
        precondition(ClaimCheck.issues("72 太阳质量",example).isEmpty)
        precondition(!ClaimCheck.issues("9 太阳质量",example).isEmpty)
        precondition(!ClaimCheck.issues("72 Mpc",example).isEmpty)
        var poolForRepair=Array(repeating:a,count:9)
        poolForRepair[8].excerpt="An additional independent measurement."
        let repair=ChatEngine.repairRequest(question:"距离",gap:"distance",draft:"需要核对[7]",kept:nil,evidence:poolForRepair,originalCount:8,webMissing:false)
        precondition(repair.ids.contains(7) && repair.ids.contains(9) && repair.ids.count<=5)
        precondition(repair.prompt.contains("[9]") && !repair.prompt.contains("[6]"))
        let good=ChatEngine.verify("学习率 0.01[1]\n<<<\n1|The measured rate is 0.01",links:[a])
        let item=SourceLink(document:"10.1234/example",title:"Example retrieval paper",page:0,excerpt:"retrieval",web:URL(string:"https://doi.org/10.1234/example"))
        let listing=Bibliography.lookup(question:"查找论文标题",keywords:"retrieval",items:[item])
        precondition(listing?.1[1]==item && listing?.0.contains("10.1234/example")==true)
        precondition(Bibliography.lookup(question:"查找论文标题",keywords:"unrelated",items:[item])==nil)
        precondition(good.1[1]?.excerpt=="The measured rate is 0.01" && good.2.isEmpty)
        for bad in ["无引用","错误编号[2]","0.1[1]","错误符号 π(a)[1]"] {
            precondition(!ChatEngine.verify(bad,links:[a]).2.isEmpty)
        }
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let docs=try ["a","b","c"].map { id -> ChatDocument in
            let file=root.appendingPathComponent(id+".sqlite")
            let index=KnowledgeIndex(identity:id,chunks:[.init(page:0,text:"keyword source-"+id)],vectors:[[1,0]],profile:"one")
            try KnowledgeStore.save(index,to:file)
            return ChatDocument(id:id,title:id,file:file)
        }
        let search=ChatRetrieval(query:"other",vector:[1,0],profile:"two",comparing:false)
        let unmatched=try search.candidates(docs)
        precondition(unmatched.isEmpty)
        precondition(ClaimCheck.issues("2 × 10^{-5} 与 32 K","2e-5 and 32K").isEmpty)
        precondition(ClaimCheck.issues("5e-7","5e-6").isEmpty==false)
        precondition(!ClaimCheck.issues("32K","32M").isEmpty)
        precondition(!ClaimCheck.issues("-0.1","0.1").isEmpty)
        precondition(ClaimCheck.issues(#"\pi_\theta(y\mid x)"#,"πθ(y∣x)").isEmpty)
        precondition(!ClaimCheck.issues("πθ(y|z)","πθ(y|x)").isEmpty)
        precondition(ParallelAnchor.locate("LongBench reports 21 datasets",lines:["任务","LongBench 包含 21 个数据集"])==1...1)
        precondition(ParallelAnchor.locate("LongBench",lines:["LongBench","LongBench"])==nil)
        precondition(ParallelAnchor.locate("2025",lines:["2025"])==nil)
        precondition(QuoteAnchor.extract("entirely invented",from:"The original paper") == nil)
        precondition(!ClaimCheck.issues("2e-5","2e5").isEmpty)
        let more=try (0..<18).map{ n ->ChatDocument in
            let file=root.appendingPathComponent("large-\(n).sqlite")
            try KnowledgeStore.save(KnowledgeIndex(identity:"\(n)",chunks:[.init(page:0,text:n==17 ? "needle":"default")],vectors:[]),to:file)
            return .init(id:String(n),title:"p",file:file)
        }
        let match=try LibrarySearch.shared.shortlist(more,query:"needle",vector:nil,profile:nil)
        precondition(match.map(\.id)==["17"])
        let excluded=try LibrarySearch.shared.shortlist(Array(more.dropLast()),query:"needle",vector:nil,profile:nil)
        precondition(!excluded.contains{$0.id=="17"})
        print("PASS scientific notation, symbol binding, translated anchors and document shortlist isolation")
        let pairs=ParagraphMap(digest:"test",pages:[[
            .init(original:"The new method is effective.",translated:"这种新方法非常有效。",source:[0.1,0.2,0.8,0.3],target:[0.1,0.25,0.85,0.38])
        ]])
        precondition(pairs.resolve("new method is effective",page:0)?.rect?[1]==0.25)
        precondition(pairs.resolve("这种新方法非常有效",page:0,reverse:true)?.rect?[1]==0.2)
        precondition(pairs.resolve("no matching source",page:0)==nil)
        precondition(pairs.resolve("The new method is effective.",page:2)==nil)
        let rewriteClient=Client()
        let rewriter=ChatEngine(client:rewriteClient,embedder:nil)
        rewriteClient.responses=[.success(#"{"question":"Which system supports 128K?"}"#),
                                  .success(#"{"question":"Which model supports 8K?"}"#)]
        let rewritten=try await rewriter.rewrite("哪种支持 128K？",history:"What system?",docs:docs)
        let preserved=try await rewriter.rewrite("哪种支持 128K？",history:"What system?",docs:docs)
        precondition(rewritten.contains("system") && preserved=="哪种支持 128K？")
        let cardFile=root.appendingPathComponent("card.sqlite")
        let cardDoc=ChatDocument(id:"card",title:"paper",file:cardFile)
        for version in ["a","b"] {
            let text="Abstract. We propose a new method for training data. Version "+version
            try KnowledgeStore.save(KnowledgeIndex(identity:version,chunks:[.init(page:0,text:text)],vectors:[]),to:cardFile)
            let card=KnowledgeCard.read(cardDoc)
            precondition(card?.identity==version && card?.entries.first?.excerpt==text)
        }
        print("PASS paragraph map, bidirectional references, follow-up constraints and knowledge card invalidation")
        let probe=Probe()
        let client=Client()
        let engine=ChatEngine(client:client,embedder:nil,reorder:.off,provider:probe)
        precondition(ClaimCheck.issues("距离 92 兆秒差距","92 (+6 -3) Mpc").isEmpty)
        precondition(ClaimCheck.issues("距离 92 Mpc","92 +6 -3 Mpc").isEmpty)
        precondition(ClaimCheck.issues("18 至 40 Hz","18–40 Hz").isEmpty)
        precondition(!ClaimCheck.issues("距离 92 Gpc","92 (+6 -3) Mpc").isEmpty)
        precondition(ClaimCheck.issues("23.1 GHz 和 24.7 GHz","23.1 and 24.7 GHz").isEmpty)
        precondition(ClaimCheck.issues("12.3 ± 0.2 Mpc","12.3\u{F0A0}±\u{F0A0}0.2 Mpc").isEmpty)
        precondition(!ClaimCheck.issues("12.3 Gpc","12.3\u{F0A0}±\u{F0A0}0.2 Mpc").isEmpty)
        precondition(!ClaimCheck.issues("(3.2 ± 0.3) × 10^8","(3.2 ± 0.3) × 10^7").isEmpty)
        let meter=TokenMeter()
        await TokenMeter.$current.withValue(meter) {
            await withTaskGroup(of:Void.self) { group in
                for i in 1...8 {
                    group.addTask {
                        await TokenMeter.measure(i%2==0 ? "even":"odd") {
                            TokenMeter.current?.record(["total_tokens":i])
                        }
                    }
                }
            }
        }
        precondition(meter.counts==[36,0,8,0] && meter.stages["even"]?.usage==[20,0,4,0])
        precondition(meter.stages["odd"]?.usage==[16,0,4,0])
        let supported:Result<String,Error> = .success(#"{"unsupported":[],"missing":[]}"#)
        client.responses=[.success("回答[1]")]
        let one=try await engine.ask("keyword",in:.init(range:.strict,ids:["a"]),library:docs,keywords:"offline")
        precondition(one.sources[1]?.document=="a" && probe.calls.isEmpty)
        precondition(client.calls.count==1 && !client.calls[0].contains("source-b"))
        let cell:Result<String,Error> = .success("结论[1]")
        client.rows=["source-a":[cell],"source-b":[cell]]
        client.responses=[.success("共同结论[1][2]"),supported]
        let two=try await engine.ask("keyword",in:.init(range:.compare,ids:["a","b"]),library:docs,keywords:"offline")
        precondition(two.answer.contains("共同结论[1][2]"))
        precondition(Set(two.sources.values.map(\.document))==["a","b"] && probe.calls.isEmpty)
        let source=SourceLink(document:"r",title:"Rate",page:0,excerpt:"The observed error rate was 7%.")
        let calc=Derivation.prepare("错误率 7% ⇒ 100% − 7% = 93% [1]",question:"正确率为百分之几")
        precondition(calc.contains(Derivation.label) && ChatEngine.verify(calc,links:[source]).2.isEmpty)
        for bad in ["错误率 9% ⇒ 100% − 9% = 91% [1]","错误率 7% ⇒ 100% − 3% = 97% [1]","错误率 7% ⇒ 100% − 7% = 93% [2]","正确率为 93% [1]"] {
            precondition(!ChatEngine.verify(Derivation.prepare(bad,question:"百分比"),links:[source]).2.isEmpty)
        }
        let reading=SourceLink(document:"d",title:"Observation",page:0,excerpt:"The total is 4.2 million, rate 36 Hz, offset —2.8. Time was 8 minutes.")
        let divided=ChatEngine.validLines("对整个样本作为一组计算时，峰值频率为36 Hz，附加偏移为999 [1]",links:[reading])
        precondition(divided?.0.contains("36 Hz")==true && divided?.0.contains("999")==false)
        precondition(ChatEngine.validLines("如果频率为36 Hz，预测为999 [1]",links:[reading])==nil)
        precondition(ChatEngine.validLines("峰值频率为36 Hz，预测为999 [2]",links:[reading])==nil)
        precondition(ChatEngine.verify("总数4.2×10⁶，偏移−2.8，耗时480秒 [1]",links:[reading]).2.isEmpty)
        precondition(!ChatEngine.verify("耗时481秒 [1]",links:[reading]).2.isEmpty)
        precondition(!ChatEngine.verify("峰值频率36 kHz [1]",links:[reading]).2.isEmpty)
        let embedded=ChatEngine.validLines("在距离8.4×10⁷米处频率为36 Hz [1]",links:[reading])
        precondition(embedded?.0.contains("36 Hz")==true && embedded?.0.contains("数值待核对")==true)
        precondition(embedded?.0.contains("8.4")==false)
        precondition(ChatEngine.validLines("在距离8.4×10⁷米处频率为37 Hz [1]",links:[reading])==nil)
        precondition(ChatEngine.validLines("在距离8.4×10⁷米处频率为36 Hz [2]",links:[reading])==nil)
        precondition(ChatEngine.validLines("计算量为8.4×10⁷ [1]",links:[reading])==nil)
        let operands=SourceLink(document:"d",title:"Counts",page:0,excerpt:"Counts were 16 and 8.")
        for bad in ["16+8=23","16−8=9","16×8=112","16÷8=3","16÷0=8"] {
            let line=Derivation.prepare("输入16和8 ⇒ "+bad+" [1]",question:"计算",links:[operands])
            precondition(!ChatEngine.verify(line,links:[operands]).2.isEmpty)
            precondition(ChatEngine.validLines(line,links:[operands])?.0.contains(bad) != true)
        }
        let computation=Derivation.prepare("原值16和题设值4 ⇒ 16÷4=4 [1]",question:"按4计算",links:[operands])
        precondition(computation.contains(Derivation.label) && ChatEngine.verify(computation,links:[operands]).2.isEmpty)
        precondition(!ChatEngine.verify("原值4 [1]",links:[operands],question:"按4计算").2.isEmpty)
        print("PASS clause recovery, conditional and scope guards, conversions and arithmetic rejection")
        let intact=ChatEngine.validLines("错误率 7% ⇒ 95% [1]",links:[source])
        precondition(intact?.0=="错误率 7%[1]")
        let difference=Derivation.prepare("31%和12% ⇒ 31 − 12 = 19 个百分点 [1]",question:"相差几个百分点")
        precondition(difference.contains(Derivation.label))
        precondition(ClaimCheck.issues("2,500,000 tokens","2.5M tokens").isEmpty)
        precondition(!ClaimCheck.issues("2,500,000 tokens","2.5M Hz").isEmpty)
        let refusal=ChatEngine.verify("论文未报告型号 17 的数据。",links:[source],question:"有型号 17 的数据吗？")
        precondition(refusal.2.isEmpty && !refusal.0.contains("17"))
        precondition(!ChatEngine.verify("未报告型号 17 的功耗为 35 W。",links:[source],question:"型号 17").2.isEmpty)
        let planned=Client()
        planned.planResponse = #"{"papers":[1],"keywords":"keyword","dimensions":["方法","条件"]}"#
        planned.responses=[supported]
        planned.rows=["source-a":[.success("方法甲[1]")],"source-b":[.failure(ReaderError("offline"))]]
        let comparison=try await ChatEngine(client:planned,embedder:nil,reorder:.off).ask("keyword",in:.init(range:.compare,ids:["a","b"]),library:docs)
        precondition(comparison.answer.contains("方法甲") && comparison.answer.contains("证据不足"))
        precondition(comparison.sources.count==1 && !planned.limits.contains(500))
        precondition(planned.calls.contains{$0.contains("source-a") && !$0.contains("source-b")})
        precondition(two.sources[1]?.document=="a" && two.sources[2]?.document=="b")
        do {
            _=try await ChatEngine.boundedReview(seconds:0.01) {
                try await Task.sleep(nanoseconds:1_000_000_000)
                return ""
            }
            preconditionFailure("review exceeded deadline")
        } catch is ReviewTimedOut {}
        // Malformed planning data and a truncated peer must not discard a valid row.
        let interrupted=Client()
        interrupted.planResponse="{broken"
        interrupted.rows=["source-a":[.success("保留结论[1]")],
                          "source-b":[.failure(OutputTruncated(limit:2600,used:2600))]]
        let recovery=ChatEngine(client:interrupted,embedder:nil,reorder:.off)
        let pair=Conversation(range:.compare,ids:["a","b"])
        let partial=try await recovery.ask("keyword",in:pair,library:docs)
        precondition(partial.answer.contains("保留结论") && partial.answer.contains("证据不足"))
        precondition(partial.sources.count==1 && partial.sources[1]?.document=="a")
        interrupted.rows=["source-a":[cell],"source-b":[cell]]
        interrupted.responses=[.success("共同结论[1][2]"),supported]
        let retried=try await recovery.ask("keyword",in:pair,library:docs)
        precondition(Set(retried.sources.values.map(\.document))==["a","b"])
        print("PASS malformed plan fallback, truncated comparison row isolation and retry")
        let flux=SourceLink(document:"a",title:"A",page:0,excerpt:"The estimate was (3.1 ± 0.4) × 108 M⊙.")
        let expanded=MeasurementFact.expand("质量 ⟦1.1⟧ [1]",links:[flux])
        precondition(expanded.contains("(3.1 ± 0.4) × 10^8 M⊙"))
        precondition(ChatEngine.verify(expanded,links:[flux]).2.isEmpty)
        precondition(!ChatEngine.verify("值 ⟦2.1⟧ [1]",links:[flux]).2.isEmpty)
        client.responses=[.success(#"{"ranks":[1],"sufficient":true}"#),.success("回答[1]")]
        _=try await engine.ask("keyword",in:.init(range:.current,ids:["a"]),library:docs,keywords:"offline")
        precondition(!client.calls.last!.contains("source-b") && probe.calls.isEmpty)
        client.responses=[.success(#"{"ranks":[1],"sufficient":false}"#),.success("回答[1]")]
        let fallback=try await engine.ask("keyword",in:.init(range:.library,ids:[]),library:docs,keywords:"public terms")
        precondition(probe.calls==["public terms"] && fallback.notice.contains("联网失败"))
        let file=root.appendingPathComponent("history.json")
        var chat=Conversation(range:.library,ids:[])
        chat.turns=[fallback]
        try Library.save(chat,to:file)
        let reloaded=Library.load(file,fallback:Conversation(range:.current,ids:[]))
        precondition(reloaded.turns.first?.sources==fallback.sources)
        print("PASS chat scope, vector profiles, balanced comparison, citation checks, offline fallback and history")
    }
}

private actor PriorityGate {
    private(set) var order=[Int]()
    func waitForBackground() async throws {
        try await wait {order.count>=2}
    }
    func enter(_ id:Int) async throws {
        order.append(id)
        if id<=2 {try await wait {order.contains(4)}}
    }
    private func wait(_ ready:()->Bool) async throws {
        for _ in 0..<500 {
            if ready() {return}
            try await Task.sleep(nanoseconds:10_000_000)
        }
        throw URLError(.timedOut)
    }
}
