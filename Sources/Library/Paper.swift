import PDFKit
import CryptoKit

extension Library {
    static func importPDF(_ url: URL, publication: ArxivPaper? = nil) throws -> Paper {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
            throw ReaderError("请选择可读取、未加密的 PDF。")
        }
        let paper = Paper(id: hash, title: url.deletingPathExtension().lastPathComponent, pages: pdf.pageCount)
        try FileManager.default.createDirectory(at: paper.directory, withIntermediateDirectories: true)
        // The content-addressed destination can exist but contain a truncated copy.
        if !FileManager.default.contentsEqual(atPath:url.path,andPath:paper.original.path) {
            try data.write(to:paper.original,options:.atomic)
        }
        let previous=try MetadataStore.load(paper)
        if let previous { try publication?.checkIdentity(of: previous) }
        let metadata=previous ?? FrontMatter.extract(pdf,filename:publication.map { $0.id.replacingOccurrences(of:"/",with:"-") + ".pdf" } ?? url.lastPathComponent,imported:Date())
        let cached=MetadataStore.cachedText(paper)
        let saved=try MetadataStore.update(paper,initial:metadata) { record in
            if let cached {FrontMatter.parse(cached,source:.parsed,into:&record)}
            publication?.merge(into: &record)
        }
        return Paper(id:hash,title:saved?.title?.text ?? paper.title,pages:paper.pages)
    }
}
