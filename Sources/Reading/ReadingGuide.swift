import Foundation

// Each tier depends only on the document and services that produced it.
struct ReadingCache {
    let figures,analysis:URL
    init(root:URL,document:String,vision:String,reader:String) {
        figures=root.appendingPathComponent("reading-v6",isDirectory:true).appendingPathComponent(document,isDirectory:true).appendingPathComponent(vision,isDirectory:true)
        analysis=figures.appendingPathComponent("analysis-v10",isDirectory:true).appendingPathComponent(reader,isDirectory:true)
    }

    func load(pageCount:Int)->ReadingGuide? {
        guard let data=try? Data(contentsOf:analysis.appendingPathComponent("guide.json")),
              let guide=try? JSONDecoder().decode(ReadingGuide.self,from:data),
              guide.valid(pageCount) else {return nil}
        return guide
    }

    func retrieval(_ guide:ReadingGuide,index:String)->URL {
        analysis.appendingPathComponent(guide.id.uuidString,isDirectory:true).appendingPathComponent(index,isDirectory:true)
    }
}

struct ReadingPointer:Codable,Equatable {
    let id:String
    let question:String
    let followUp:String
    let pages:[Int]
}

struct ReadingGuide:Codable {
    let id:UUID
    let plan:Outline
    let example:Study.Story
    let assets:[Illustration]
    let facts:FactSheet

    func valid(_ count:Int)->Bool {
        plan.valid(count) && example.valid && assets.allSatisfy { (0..<count).contains($0.page) }
    }

    func opening(firstParagraph:String, reviewed:String? = nil)->String {
        let overview = reviewed ?? plan.overview
        if example.outlineOnly == true {return overview}
        if let teaching=example.teaching { return firstParagraph.contains(teaching.question) ? overview:teaching.question+"　"+overview }
        let scene=example.scene
        guard let c=example.contrast else {
            return firstParagraph.contains(scene) ? overview:overview+"　虚构示例："+scene
        }
        let answer=c.answer.trimmingCharacters(in:.punctuationCharacters)
        if !answer.isEmpty && firstParagraph.contains(answer) {return overview}
        return overview+"　虚构示例："+scene+" "+c.question+" "+c.answer
    }

    func pointers(quick:Bool,section:Int)->[ReadingPointer] {
        plan.topics.indices.compactMap { i in
            guard (quick ? plan.briefIndex(i):i)==section else {return nil}
            let topic=plan.topics[i]
            let question=topic.followUp?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            return ReadingPointer(id:id.uuidString+"-\(i)",question:topic.question,
                                  followUp:question.isEmpty ? topic.question:question,pages:topic.pages)
        }
    }
}

extension Outline {
    static let scopeRule="""
    标题、导语、图解及正文独立阅读时也要成立。直接核对原文定理与表注。定理写清定义域、输入和输出限制、存在或任意、充分或必要、上下界和何时取等；不能把特例推广为一般结论。综述交代起点和关键分支。实验区分筛选、测量和识别因果各自需要的条件，联合效果不能归给单个环节。保留主结果的样本量、不确定度、单位和配对基线；逐一展开括号内外的组别与行列，不能交换维度。资源节省按指标分别列出，不能混用。缺证据时收窄表述。
    """
    static let guidance="""
    \(scopeRule)
    速读和精读共用一条论证线。每个知识点给出 takeaway（40字内的一句有条件结论）、briefSection（整数，1现象与困难、2核心洞察、3原理、4实验或论证、5边界），以及 followUp（读完以后值得查原文的一个具体追问，不能重复标题或假设未经证实的结果）。按知识点顺序推进，覆盖五部分。主体、适用条件和比较对象要明确。不要将彼此独立的消融差值相加或排名。
    """

    func briefIndex(_ i:Int)->Int {
        if let n=topics[i].briefSection,(1...5).contains(n) { return n-1 }
        return min(4,i*4/max(1,topics.count-1))
    }

    var route:String {
        topics.indices.map { i in
            let topic=topics[i]
            return "速读第\(briefIndex(i)+1)节 / 精读第\(i+1)节　"+topic.question+" "+(topic.takeaway ?? "")+" P"+topic.pages.map(String.init).joined(separator:",")
        }.joined(separator:"\n")
    }
}

extension Study {
    func understand(_ cache:ReadingCache) async throws -> ReadingGuide {
        try Task.checkCancellation()
        let file=cache.analysis.appendingPathComponent("guide.json")
        if let saved=cache.load(pageCount:pages.count), saved.example.teaching?.grounded(in:pages) != false {
            await report("复用图表、事实和全文阅读主线")
            try index.persist(saved.facts,experiments:Experiment.extract(saved.assets))
            return saved
        }
        var shared=self
        shared.folder=cache.figures
        let assets=try await shared.inventory()
        shared.folder=cache.analysis
        shared.sheet=try await shared.extractSheet(assets)
        let plan=try await shared.plan(assets)
        let example=try await shared.story(plan,assets:assets)
        let guide=ReadingGuide(id:UUID(),plan:plan,example:example,assets:assets,facts:shared.sheet)
        guard guide.valid(pages.count) else { throw ReaderError("阅读主线或证据页码无效。") }
        try Task.checkCancellation()
        try Library.save(guide,to:file)
        return guide
    }

    func generate(_ guide:ReadingGuide,quick:Bool,retrieval:URL) async throws -> StudyArticle {
        var search=self
        search.folder=retrieval
        await report(quick ? "检索速读证据":"检索精读证据")
        let evidence=try await search.contexts(guide.plan)
        var writer=self
        writer.sheet=guide.facts
        writer.folder=folder.appendingPathComponent(guide.id.uuidString)
        var article=try await writer.compose(quick:quick,plan:guide.plan,example:guide.example,contexts:evidence,assets:guide.assets)
        if !quick {
            article.lead=guide.opening(firstParagraph:article.sections.first?.paras.first ?? "",reviewed:article.lead)
        }
        for i in article.sections.indices {
            article.sections[i].topics=guide.pointers(quick:quick,section:i)
        }
        return article
    }
}
