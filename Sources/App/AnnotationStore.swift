import PDFKit
import CryptoKit

// Version-scoped storage. Never transfer page rectangles between PDF files.
enum AnnotationStore {
    static func location(_ paper:Paper,translated:Bool)throws->URL {
        guard translated else {return paper.directory.appendingPathComponent("Highlights.json")}
        let data=try Data(contentsOf:paper.translation,options:.mappedIfSafe)
        let digest=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        return paper.directory.appendingPathComponent("Highlights-"+digest+".json")
    }

    static func backup(_ file:URL)->URL {file.appendingPathExtension("backup")}
    static func draft(_ file:URL)->URL {file.appendingPathExtension("draft")}

    static func read(_ url:URL,pages:Int)throws->[TextHighlight] {
        let rows=try JSONDecoder().decode([TextHighlight].self,from:Data(contentsOf:url))
        guard Set(rows.map(\.id)).count==rows.count,rows.allSatisfy({!$0.lines.isEmpty && $0.lines.allSatisfy {
            (0..<pages).contains($0.page) && !$0.rect.isEmpty && $0.rect.minX.isFinite &&
            $0.rect.minY.isFinite && $0.rect.maxX.isFinite && $0.rect.maxY.isFinite
        }}) else {throw ReaderError("批注位置无效")}
        return rows
    }

    static func save(_ rows:[TextHighlight],to url:URL)throws {
        let data=try JSONEncoder().encode(rows)
        try data.write(to:url,options:.atomic)
        do {try data.write(to:backup(url),options:.atomic)}
        catch {Journal.write("批注已保存，备份更新失败")}
    }

    static func versions(in folder:URL,excluding file:URL?)throws->[URL] {
        let urls=try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.contentModificationDateKey])
        let files=Set(urls.map{$0.pathExtension=="backup" ? $0.deletingPathExtension():$0})
        return files.filter{$0.lastPathComponent.hasPrefix("Highlights-") && $0.pathExtension=="json" && $0.path != file?.path}
            .sorted { (try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast >
                      (try? $1.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
    }

    // A pending edit may belong to a revision that is no longer open.
    static func historicalRows(_ file:URL)throws->[TextHighlight] {
        var rows=try (try? read(file,pages:Int.max)) ?? read(backup(file),pages:Int.max)
        if let data=try? Data(contentsOf:draft(file)),
           let edit=try? JSONDecoder().decode(Draft.self,from:data),
           let index=rows.firstIndex(where:{$0.id==edit.id && $0.note==edit.before}) {
            rows[index].note=edit.text.isEmpty ? nil:edit.text
        }
        return rows
    }

    static func archived(in folder:URL,excluding file:URL?,onDamage:()->Void)throws->[TextHighlight] {
        var seen=Set<UUID>(),result=[TextHighlight]()
        for url in try versions(in:folder,excluding:file) {
            guard let rows=try? historicalRows(url) else {onDamage();continue}
            for row in rows where seen.insert(row.id).inserted {result.append(row)}
        }
        return result
    }

    // Exact, unique text on the same page only. A short or repeated phrase stays in the archive.
    static func relocate(_ old:TextHighlight,in doc:PDFDocument)->TextHighlight? {
        guard let first=old.lines.first,old.lines.allSatisfy({$0.page==first.page}),
              old.text.filter({!$0.isWhitespace}).count>=12,
              let page=doc.page(at:first.page),let text=page.string as NSString? else {return nil}
        let range=text.range(of:old.text,options:.literal)
        guard range.location != NSNotFound,
              range==text.range(of:old.text,options:[.backwards,.literal]),
              let selection=page.selection(for:range),selection.string==old.text,
              var row=TextHighlight(selection,in:doc) else {return nil}
        row.modified=old.modified
        row.id=old.id
        row.color=old.color
        row.note=old.note
        return row
    }

    struct Draft:Codable {
        let id:UUID
        let before:String?
        let text:String
    }
    static func load(_ file:URL,document:PDFDocument,translated:Bool,notice:(String)->Void)throws->[TextHighlight] {
        let fm=FileManager.default
        var entries=[TextHighlight]()
        if fm.fileExists(atPath:file.path) || fm.fileExists(atPath:backup(file).path) {
            do {entries=try read(file,pages:document.pageCount)}
            catch {
                entries=try read(backup(file),pages:document.pageCount)
                if fm.fileExists(atPath:file.path) {
                    try fm.copyItem(at:file,to:file.appendingPathExtension(UUID().uuidString+".damaged"))
                }
                try save(entries,to:file)
                notice("已从本地备份恢复批注")
            }
        } else if translated,let previous=try versions(in:file.deletingLastPathComponent(),excluding:file).first {
            guard let prior=try? historicalRows(previous) else {
                notice("旧译文批注无法读取，原文件已保留")
                return []
            }
            entries=prior.compactMap{relocate($0,in:document)}
            try save(entries,to:file)
            if !prior.isEmpty {notice("已定位 \(entries.count) 条批注，其余可在「旧译文」查看")}
        }
        let pending=draft(file)
        if fm.fileExists(atPath:pending.path) {
            if let saved=try? JSONDecoder().decode(Draft.self,from:Data(contentsOf:pending)),
               let i=entries.firstIndex(where:{$0.id==saved.id}),
               entries[i].note==saved.before || entries[i].note==saved.text {
                entries[i].note=saved.text.isEmpty ? nil:saved.text
                try save(entries,to:file)
                try? fm.removeItem(at:pending)
                notice("已恢复上次编辑的备注")
            } else {
                try fm.moveItem(at:pending,to:pending.appendingPathExtension(UUID().uuidString+".conflict"))
                notice("未合并的备注草稿已在本地保留")
            }
        }
        return entries
    }
}
