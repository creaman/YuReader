import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// One immutable snapshot per PDF. All page numbers in the index are zero-based.
struct KnowledgeIndex {
    let identity: String
    let chunks: [Evidence.Chunk]
    let vectors: [[Float]]

    var file:URL?
    var profile:String?
    var facts:[PaperFact]=[]
    var experiments:[Experiment]=[]

    struct Hit {
        let chunk: Evidence.Chunk
        let score: Double
    }

    static func load(_ url: URL) -> Self? {
        if let db=try? KnowledgeStore(url),let snapshot=try? db.read(url) {return snapshot}
        return nil
    }

    func persist(_ sheet:FactSheet,experiments:[Experiment]=[]) throws {
        guard let file, facts != sheet.facts || self.experiments != experiments else {return}
        var updated=self
        updated.facts=sheet.facts
        updated.experiments=experiments
        try KnowledgeStore.save(updated,to:file)
    }

    static func prepare(_ pages:[ParsedPage], identity:String, file:URL, client:Client?,
                        progress:@escaping @MainActor (String)->Void) async throws -> Self {
        let chunks = Evidence.split(pages)
        guard !chunks.isEmpty else { throw ReaderError("未提取到正文，请尝试高级文档解析。") }
        let existing=load(file)
        let profile=client?.vectorProfile
        if let old = existing, old.identity == identity,
           (profile == nil || (!old.vectors.isEmpty && old.profile == profile)),
           old.chunks.elementsEqual(chunks,by:{ $0.text == $1.text && $0.page == $1.page }) {
            return old
        }
        var vectors = [[Float]]()
        if let client {
            let cache = file.deletingLastPathComponent().appendingPathComponent("batches-"+identity)
            vectors = try await Evidence.build(chunks,client:client,cache:cache,report:progress)
            guard let size = vectors.first?.count, size > 0,
                  vectors.allSatisfy({$0.count == size}) else { throw ReaderError("向量维度不一致") }
        }
        try Task.checkCancellation()
        let prior=FactSheet(facts:existing?.facts ?? []).grounded(in:pages)
        var index=Self(identity:identity,chunks:chunks,vectors:vectors,file:file,facts:prior.facts,experiments:existing?.chunks.map(\.text)==chunks.map(\.text) ? existing?.experiments ?? []:[])
        index.profile=profile
        try KnowledgeStore.save(index,to:file)
        return index
    }

    static func terms(_ text:String) -> [String] {
        var words = [String](), token = "", last = ""
        for c in text.lowercased() {
            if c.isASCII && (c.isLetter || c.isNumber) { token.append(c); last = ""; continue }
            if !token.isEmpty { words.append(token); token = "" }
            if c.isLetter {
                if !last.isEmpty { words.append(last+String(c)) }
                last = String(c)
            } else { last = "" }
        }
        if !token.isEmpty { words.append(token) }
        return words
    }

    /// BM25 + cosine reciprocal rank fusion. Structural page hints never exclude other evidence.
    func search(query:String, vector:[Float]?, pages:Set<Int> = [], limit:Int = 8) -> [Hit] {
        guard !chunks.isEmpty,limit > 0 else { return [] }
        let db=file.flatMap{try? KnowledgeStore($0)}
        let ids=(try? db?.matches(query)) ?? []
        let matched=Set(Self.terms(query))
        var ranks = [Int:Double]()
        func fuse(_ scores:[(Int,Double)]) {
            for (rank,item) in scores.sorted(by:{ $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }).prefix(20).enumerated() {
                ranks[item.0,default:0] += 1/Double(31+rank)
            }
        }
        var semantic=[(Int,Double)]()
        if db != nil {
            for (rank,i) in ids.enumerated() where chunks.indices.contains(i) {
                ranks[i,default:0]+=1/Double(31+rank)
            }
        } else {
            fuse(chunks.enumerated().compactMap { i,c in
                let count=matched.intersection(Self.terms(c.text)).count
                return count>0 ? (i,Double(count)):nil
            })
        }
        for i in chunks.indices {
            if let vector,!vector.isEmpty,vectors.indices.contains(i),vectors[i].count==vector.count {
                #if canImport(Accelerate)
                let dot=vDSP.dot(vectors[i],vector)
                #else
                let dot=zip(vectors[i],vector).reduce(Float(0)){$0+$1.0*$1.1}
                #endif
                if dot>0 {semantic.append((i,Double(dot)))}
            }
            if pages.contains(chunks[i].page) {ranks[i,default:0]+=0.032}
        }
        fuse(semantic)
        var perPage = [Int:Int](), results = [Hit]()
        for (i,score) in ranks.sorted(by:{ $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }) {
            let p = chunks[i].page
            if perPage[p,default:0]>=2 { continue }
            perPage[p,default:0] += 1
            results.append(Hit(chunk:chunks[i],score:score))
            if results.count == limit { break }
        }
        return results
    }
}
