import Foundation

/// Cache immutable snapshots by file generation, not by the editable paper title.
/// Atomic replacements and removals therefore cannot reuse a stale generation.
final class ChatCatalog: @unchecked Sendable {
    static let shared=ChatCatalog()
    private final class Entry:NSObject {
        let index:KnowledgeIndex
        init(_ index:KnowledgeIndex) {self.index=index}
    }
    private let cache=NSCache<NSString,Entry>()
    private init() {
        cache.countLimit=12
        cache.totalCostLimit=64*1024*1024
    }
    func lookup(_ file:URL) -> KnowledgeIndex? {
        guard let attrs=try? FileManager.default.attributesOfItem(atPath:file.path),
              let inode=attrs[.systemFileNumber] as? NSNumber,
              let modified=attrs[.modificationDate] as? Date else {return KnowledgeIndex.load(file)}
        let key="\(file.path)|\(inode)|\(modified.timeIntervalSince1970)" as NSString
        if let item=cache.object(forKey:key) {return item.index}
        guard let value=KnowledgeIndex.load(file) else {return nil}
        let cost=value.chunks.reduce(0){$0+$1.text.utf8.count}+value.vectors.reduce(0){$0+$1.count*4}
        cache.setObject(Entry(value),forKey:key,cost:cost)
        return value
    }
}

/// Document-level BM25 and centroid shortlist. Full chunk vectors remain in each SQLite snapshot.
final class LibrarySearch: @unchecked Sendable {
    static let shared=LibrarySearch()
    private let lock=NSLock()
    private struct Summary:Codable {
        let generation:String
        let frequency:[String:Int]
        let count:Int
        let profile:String?
        let center:[Float]
    }
    private var entries=[URL:Summary]()
    private func summary(_ doc:ChatDocument)->Summary? {
        guard let a=try? FileManager.default.attributesOfItem(atPath:doc.file.path),
              let inode=a[.systemFileNumber] as? NSNumber,let time=a[.modificationDate] as? Date else {return nil}
        let generation="\(inode):\(time.timeIntervalSince1970):\(doc.title)"
        if let entry=entries[doc.file],entry.generation==generation {return entry}
        let file=doc.file.appendingPathExtension("summary")
        if let entry=(try? PropertyListDecoder().decode(Summary.self,from:Data(contentsOf:file))),entry.generation==generation {
            entries[doc.file]=entry
            return entry
        }
        guard let snapshot=ChatCatalog.shared.lookup(doc.file) else {return nil}
        var freq=[String:Int](),count=0
        for text in [doc.title]+snapshot.chunks.map(\.text) {
            for term in KnowledgeIndex.terms(text) {freq[term,default:0]+=1;count+=1}
        }
        var center=[Float](repeating:0,count:snapshot.vectors.first?.count ?? 0)
        for vector in snapshot.vectors where vector.count==center.count {
            for i in center.indices {center[i]+=vector[i]}
        }
        let item=Summary(generation:generation,frequency:freq,count:count,profile:snapshot.profile,center:(try? Evidence.normalized(center)) ?? [])
        if FileManager.default.fileExists(atPath:doc.file.path),let data=try? PropertyListEncoder().encode(item) {
            try? data.write(to:file,options:.atomic)
        }
        entries[doc.file]=item
        return item
    }
    func shortlist(_ docs:[ChatDocument],query:String,vector:[Float]?,profile:String?) throws -> [ChatDocument] {
        guard docs.count>16 else {return docs}
        lock.lock()
        defer {lock.unlock()}
        let files=Set(docs.map(\.file))
        entries=entries.filter{files.contains($0.key)}
        let terms=Set(KnowledgeIndex.terms(query))
        var rows=[(ChatDocument,Summary)](),df=[String:Int](),length=0
        for d in docs {
            try Task.checkCancellation()
            guard let row=summary(d) else {continue}
            rows.append((d,row));length+=row.count
            for term in terms where row.frequency[term] != nil {df[term,default:0]+=1}
        }
        let n=Double(rows.count),avg=Double(max(1,length))/max(1,n)
        var lexical=[(Int,Double)](),semantic=[(Int,Double)]()
        for (i,pair) in rows.enumerated() {
            let (doc,row)=pair
            var score=Double(terms.intersection(KnowledgeIndex.terms(doc.title)).count)*5
            for term in terms {
                guard let f=row.frequency[term] else {continue}
                let idf=log((n+1)/(Double(df[term] ?? 0)+0.5))
                score+=idf*Double(f)*2.2/(Double(f)+1.2*(0.25+0.75*Double(row.count)/avg))
            }
            if score>0 {lexical.append((i,score))}
            if let vector,profile != nil,row.profile==profile,row.center.count==vector.count {
                semantic.append((i,Double(zip(vector,row.center).reduce(Float(0)){$0+$1.0*$1.1})))
            }
        }
        var ranks=[Int:Double]()
        for list in [lexical,semantic] {
            for (rank,item) in list.sorted(by:{$0.1==$1.1 ? $0.0<$1.0:$0.1>$1.1}).enumerated() {
                ranks[item.0,default:0]+=1/Double(31+rank)
            }
        }
        if ranks.isEmpty {return docs}
        return ranks.keys.sorted{a,b in
            let x=ranks[a]!,y=ranks[b]!
            return x==y ? a<b:x>y
        }.prefix(16).map{rows[$0].0}
    }
}
