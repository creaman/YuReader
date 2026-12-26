import PDFKit
import CryptoKit

extension Paper {
    var brief:URL { directory.appendingPathComponent("quick.json") }
    var knowledge:URL { directory.appendingPathComponent("Knowledge") }
    var snapshot:URL { knowledge.appendingPathComponent("index.sqlite") }
    var indexed:Bool { FileManager.default.fileExists(atPath:snapshot.path) }
}

extension Reader {
    func processStudy(_ paper:Paper,kind:JobKind,id:UUID,settings:Preferences) async throws {
        let pages=try await preparePages(paper,id:id,settings:settings)
        let strict=settings.ragMode == .on
        let embedder:Client?
        if strict { embedder=try settings.resolve(.embedding) }
        else { embedder=settings.ragMode == .off ? nil:try? settings.resolve(.embedding) }
        let identity=[embedder?.base.absoluteString ?? "",embedder?.model ?? "local","v1"]
        let hash=SHA256.hash(data:Data((identity+pages.map(\.text)).joined(separator:"\0").utf8)).map{String(format:"%02x",$0)}.joined()
        let report:@MainActor (String)->Void = { [weak self] in self?.queue.report(id,$0) }
        report("建立索引")
        let index:KnowledgeIndex
        do {
            index=try await KnowledgeIndex.prepare(pages,identity:hash,file:paper.snapshot,client:embedder,progress:report)
        } catch {
            try Task.checkCancellation()
            guard !strict,embedder != nil else { throw error }
            Journal.write("向量服务不可用，保留关键词索引 · \(error.localizedDescription)")
            index=try await KnowledgeIndex.prepare(pages,identity:hash,file:paper.snapshot,client:nil,progress:report)
        }
        indexedIDs.insert(paper.id)
        func digest(_ fields:[String])->String {
            SHA256.hash(data:Data(fields.joined(separator:"\0").utf8)).map{String(format:"%02x",$0)}.joined()
        }
        let encoder=JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let content=SHA256.hash(data:try encoder.encode(pages)).map{String(format:"%02x",$0)}.joined()
        func serviceID(_ role:Purpose)->String {
            let item=settings.spec(role)
            return digest([item.connection.uuidString,settings.connection(item.connection)?.address ?? "",settings.connection(item.connection)?.provider.rawValue ?? "",item.model])
        }
        let cache=ReadingCache(root:paper.directory,document:content,
                               vision:settings.vision ? serviceID(.vision):"text",reader:serviceID(.reading))
        if kind == .knowledge {
            if let guide=cache.load(pageCount:pages.count) {
                try index.persist(guide.facts,experiments:Experiment.extract(guide.assets))
            } else if index.facts.isEmpty {
                try index.persist(FactSheet(facts:FactSheet.sampleGroups(pages)),experiments:index.experiments)
            }
            return
        }
        var client=try settings.resolve(.reading)
        var vision=settings.vision ? try settings.resolve(.vision):nil
        client.forStudy = true
        vision?.forStudy = true
        guard let document=PDFDocument(url:paper.original) else { throw ReaderError("原文不可读。") }
        var study=Study(pages:pages,index:index,client:client,embedder:embedder,vision:vision,folder:paper.checkpoint(id),image:{ i in
            guard let doc=PDFDocument(url:paper.original),let page=doc.page(at:i),
                  let data=Analysis.jpeg(page,width:1800) else { throw ReaderError("无法渲染图表页。") }
            return data
        },report:report,strict:strict)
        let guide=try await study.understand(cache)
        let retrieval=cache.retrieval(guide,index:digest([hash,index.profile ?? "local",String(index.vectors.isEmpty)]))
        let isQuick=kind == .quick
        study.rerank=settings.reorders(quick:isQuick)
        let article=try await study.generate(guide,quick:isQuick,retrieval:retrieval)
        try Task.checkCancellation()
        func locate(_ i:Int,_ q:String)->Citation? {
            guard let page=document.page(at:i) else { return nil }
            return Analysis.locate(page,parsed:pages[i],index:i,quote:q)
        }
        var result=article.notes(model:client.model,assets:guide.assets,pages:pages,quick:isQuick,cells:{ document.page(at:$0).map(Analysis.numericCells) ?? [] },locate:locate)
        guide.example.teaching?.attach(to:&result,locate:locate)
        try Library.save(result,to:isQuick ? paper.brief:paper.notes)
        publish(result,quick:isQuick,for:paper)
    }
}
