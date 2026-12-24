import PDFKit

enum Analysis {
    static func lines(_ page: PDFPage) -> [PDFSelection] {
        page.selection(for: page.bounds(for: .cropBox))?.selectionsByLine().filter {
            !($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? []
    }

    static func jpeg(_ page: PDFPage, width: CGFloat, box: [Double]? = nil) -> Data? {
        jpegWithSize(page, width:width, box:box)?.data
    }

    static func jpegWithSize(_ page:PDFPage, width:CGFloat, box:[Double]?) -> (data:Data,width:Int,height:Int)? {
        let bounds = page.bounds(for: .cropBox)
        let size = CGSize(width: width, height: width * bounds.height / bounds.width)
        let image = page.thumbnail(of: size, for: .cropBox)
        guard var bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        if let box, box.count == 4 {
            let w = Double(bitmap.width), h = Double(bitmap.height)
            let rect = CGRect(x: box[0]*w, y: box[1]*h, width: (box[2]-box[0])*w, height: (box[3]-box[1])*h)
            guard let crop = bitmap.cropping(to: rect) else { return nil }
            bitmap = crop
        }
        guard let bytes = NSBitmapImageRep(cgImage: bitmap).representation(using: .jpeg, properties: [.compressionFactor: 0.84]) else { return nil }
        return (bytes,bitmap.width,bitmap.height)
    }


}

extension Analysis {
    static func numericCells(_ page:PDFPage) -> [OCRLine] {
        guard let text=page.string,let regex=try? NSRegularExpression(pattern:#"\d+(?:\.\d+)?"#) else { return [] }
        let bounds=page.bounds(for:.cropBox)
        guard bounds.width>0,bounds.height>0 else { return [] }
        return regex.matches(in:text,range:NSRange(text.startIndex...,in:text)).compactMap { item in
            guard let span=page.selection(for:item.range),let value=span.string else { return nil }
            let box=span.bounds(for:page)
            guard !box.isEmpty,bounds.contains(box) else { return nil }
            return OCRLine(text:value,rect:[(box.minX-bounds.minX)/bounds.width,(bounds.maxY-box.maxY)/bounds.height,box.width/bounds.width,box.height/bounds.height])
        }
    }
}
