import CryptoKit
import PDFKit

enum Translation {
    static func run(_ paper: Paper, scan:Scan, client: Client, qps: Int, id:UUID, report: @escaping (String) -> Void) throws {
        let files = FileManager.default
        let work = paper.checkpoint(id)
        let inputFile = work.appendingPathComponent("input.pdf")
        let finished = work.appendingPathComponent("result.mono.pdf")
        if files.fileExists(atPath:finished.path) {
            do {
                try publish(finished,paper:paper)
                return
            } catch is ReaderError {
                // Rebuild a damaged merge from valid batches, preserving any published PDF.
                try files.moveItem(at:finished,to:work.appendingPathComponent("invalid-" + UUID().uuidString + ".pdf"))
                report("译文合并文件损坏，正在从已完成的批次恢复")
            }
        }
        try Task.checkCancellation()
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        if !files.fileExists(atPath:inputFile.path) {
            try Data(contentsOf:paper.original,options:.mappedIfSafe).write(to:inputFile,options:.atomic)
        }
        if scan.pages.contains(where: { $0.ocr?.isEmpty == false }) {
            report("准备扫描页文字层")
            try Library.save(scan.pages.map(\.figures),to:work.appendingPathComponent("scan-figures.json"))
            try Library.save(scan.pages.map { $0.ocr ?? [] },to:work.appendingPathComponent("ocr-lines.json"))
        }
        try LocalEngine.run("Translate",script:"translate",id:id,work:work,arguments:[
            inputFile.path,"--openai","--openai-base-url",client.base.absoluteString,
            "--openai-model",client.model,"--lang-out","zh","--no-dual","--output",work.path,
            "--qps",String(qps),"--openai-timeout","90"
        ],key:client.key,provider:client.provider,report:report)
        try publish(finished,paper:paper)
    }

    private static func publish(_ url:URL,paper:Paper) throws {
        guard let translated = PDFDocument(url: url), translated.pageCount == paper.pages else { throw ReaderError("译文缺失或页数不匹配，已保留原文。") }
        let hasChinese = (0..<translated.pageCount).contains { index in
            translated.page(at: index)?.string?.range(of: "[一-龥]{4}", options: .regularExpression) != nil
        }
        guard hasChinese else { throw ReaderError("未在译文中检测到连续中文，请检查翻译模型配置。") }
        try Task.checkCancellation()
        try Data(contentsOf: url).write(to: paper.translation, options: .atomic)
        let sidecar=url.deletingLastPathComponent().appendingPathComponent("alignment.json")
        if let bytes=try? Data(contentsOf:sidecar) {try? bytes.write(to:paper.alignment,options:.atomic)}
        else {try? FileManager.default.removeItem(at:paper.alignment)}
    }
}

extension Paper {
    var alignment:URL {directory.appendingPathComponent("translation-map.json")}
    func verifiedMap()->ParagraphMap? {
        guard let map=Library.load(alignment,fallback:Optional<ParagraphMap>.none),
              map.pages.count==pages,let data=try? Data(contentsOf:translation,options:.mappedIfSafe),
              SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==map.digest else {return nil}
        return map
    }
}
