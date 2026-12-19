import Foundation
import SQLite3

/// Each operation owns its statements. Readers see a complete snapshot during replacement.
final class KnowledgeStore {
    private let db:OpaquePointer
    private static let copyValue=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
    init(_ url:URL,create:Bool=false) throws {
        var handle:OpaquePointer?
        let flags=create ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(url.path,&handle,flags,nil)==SQLITE_OK,let handle else {
            sqlite3_close(handle)
            throw ReaderError("无法打开知识库索引。")
        }
        db=handle
    }
    deinit { sqlite3_close(db) }

    private func sql(_ query:String,_ args:[String]=[],blob:Data?=nil,
                     row:(OpaquePointer)throws->Void={_ in}) throws {
        var stmt:OpaquePointer?
        func error()->ReaderError { ReaderError("知识库索引 · "+String(cString:sqlite3_errmsg(db))) }
        guard sqlite3_prepare_v2(db,query,-1,&stmt,nil)==SQLITE_OK,let stmt else {throw error()}
        defer {sqlite3_finalize(stmt)}
        for (i,value) in args.enumerated() {
            guard sqlite3_bind_text(stmt,Int32(i+1),value,-1,Self.copyValue)==SQLITE_OK else {throw error()}
        }
        if let blob {
            let code=blob.withUnsafeBytes{sqlite3_bind_blob(stmt,Int32(args.count+1),$0.baseAddress,Int32($0.count),Self.copyValue)}
            guard code==SQLITE_OK else {throw error()}
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try row(stmt)
            case SQLITE_DONE: return
            default: throw error()
            }
        }
    }

    private func text(_ s:OpaquePointer,_ i:Int32)->String {
        guard let p=sqlite3_column_text(s,i) else {return ""}
        return String(cString:p)
    }

    private func populate(_ index:KnowledgeIndex) throws {
        try sql("BEGIN")
        try sql("CREATE TABLE embedding(profile TEXT)")
        if let profile=index.profile {try sql("INSERT INTO embedding VALUES(?)",[profile])}
        try sql("CREATE TABLE meta(identity TEXT, dimension INTEGER)")
        try sql("INSERT INTO meta VALUES(?,?)",[index.identity,String(index.vectors.first?.count ?? 0)])
        try sql("CREATE TABLE chunks(page INTEGER, body TEXT, vector BLOB)")
        try sql("CREATE VIRTUAL TABLE terms USING fts5(words, tokenize='unicode61')")
        try sql("CREATE TABLE facts(category TEXT,subject TEXT,condition TEXT,value TEXT,page INTEGER,quote TEXT)")
        try sql("CREATE VIRTUAL TABLE fact_terms USING fts5(words)")
        for (i,c) in index.chunks.enumerated() {
            try Task.checkCancellation()
            let bytes:Data?=index.vectors.isEmpty ? nil:index.vectors[i].withUnsafeBytes{Data($0)}
            try sql("INSERT INTO chunks VALUES(?,?,?)",[String(c.page),c.text],blob:bytes)
            try sql("INSERT INTO terms VALUES(?)",[KnowledgeIndex.terms(c.text).joined(separator:" ")])
        }
        for fact in index.facts {
            try sql("INSERT INTO facts VALUES(?,?,?,?,?,?)",[fact.category,fact.subject,fact.condition,fact.value,String(fact.page),fact.quote])
            try sql("INSERT INTO fact_terms VALUES(?)",[KnowledgeIndex.terms(fact.line+" "+fact.quote).joined(separator:" ")])
        }
        try sql("CREATE TABLE experiments(source TEXT, model TEXT, training TEXT, evaluation TEXT, dataset TEXT, metric TEXT, value TEXT, page INTEGER, row_no INTEGER, col_no INTEGER, PRIMARY KEY(source,row_no,col_no))")
        for e in index.experiments {
            try Task.checkCancellation()
            try sql("INSERT INTO experiments VALUES(?,?,?,?,?,?,?,?,?,?)",[e.table,e.model,e.training,e.evaluation,e.dataset,e.metric,e.value,String(e.page),String(e.row),String(e.column)])
        }
        try sql("CREATE INDEX by_metric ON experiments(dataset,metric,model,training,evaluation)")
        try sql("COMMIT")
    }

    static func save(_ index:KnowledgeIndex,to url:URL) throws {
        let parent=url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true)
        let temp=parent.appendingPathComponent(UUID().uuidString+".sqlite")
        defer {try? FileManager.default.removeItem(at:temp)}
        try KnowledgeStore(temp,create:true).populate(index)
        try Task.checkCancellation()
        guard rename(temp.path,url.path)==0 else {throw ReaderError("知识库索引替换失败。")}
    }

    func read(_ file:URL) throws ->KnowledgeIndex {
        var id="",dim=0,chunks=[Evidence.Chunk](),vectors=[[Float]](),facts=[PaperFact]()
        try sql("SELECT identity,dimension FROM meta") {s in
            id=text(s,0); dim=Int(sqlite3_column_int(s,1))
        }
        try sql("SELECT page,body,vector FROM chunks ORDER BY rowid") {s in
            let page=Int(sqlite3_column_int(s,0))
            guard page>=0 else {throw ReaderError("索引页码无效。")}
            chunks.append(.init(page:page,text:text(s,1)))
            if dim>0 {
                guard Int(sqlite3_column_bytes(s,2))==dim*4,let ptr=sqlite3_column_blob(s,2) else {throw ReaderError("向量索引损坏。")}
                var values=[Float](repeating:0,count:dim)
                values.withUnsafeMutableBytes{$0.copyMemory(from:UnsafeRawBufferPointer(start:ptr,count:dim*4))}
                guard values.allSatisfy({$0.isFinite}) else {throw ReaderError("向量无效。")}
                vectors.append(values)
            }
        }
        try sql("SELECT * FROM facts ORDER BY rowid") {s in
            facts.append(.init(category:text(s,0),subject:text(s,1),condition:text(s,2),value:text(s,3),page:Int(sqlite3_column_int(s,4)),quote:text(s,5)))
        }
        guard !id.isEmpty,!chunks.isEmpty else {throw ReaderError("空索引。")}
        var experiments=[Experiment]()
        try sql("SELECT source,model,training,evaluation,dataset,metric,value,page,row_no,col_no FROM experiments ORDER BY rowid") { s in
            experiments.append(Experiment(table:text(s,0),model:text(s,1),training:text(s,2),evaluation:text(s,3),
                dataset:text(s,4),metric:text(s,5),value:text(s,6),page:Int(sqlite3_column_int(s,7)),
                row:Int(sqlite3_column_int(s,8)),column:Int(sqlite3_column_int(s,9))))
        }
        var profile:String?
        try sql("SELECT profile FROM embedding") {profile=text($0,0)}
        return KnowledgeIndex(identity:id,chunks:chunks,vectors:vectors,file:file,profile:profile,facts:facts,experiments:experiments)
    }

    func matches(_ query:String,facts:Bool=false) throws ->[Int] {
        var seen=Set<String>(),ids=[Int]()
        let terms=KnowledgeIndex.terms(query).filter{seen.insert($0).inserted}.prefix(96)
        guard !terms.isEmpty else {return []}
        let expression=terms.map{"\""+$0+"\""}.joined(separator:" OR ")
        let table=facts ? "fact_terms":"terms"
        try sql("SELECT rowid FROM \(table) WHERE \(table) MATCH ? ORDER BY bm25(\(table)),rowid LIMIT 20",[expression]) {
            ids.append(Int(sqlite3_column_int($0,0))-1)
        }
        return ids
    }
}
