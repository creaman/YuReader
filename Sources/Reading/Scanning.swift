import PDFKit
import Vision

struct Scan:Codable {
    var pages = [ParsedPage]()
    var weak = 0
    var complex = 0
    var recommended:Bool { ReadingPolicy.recommend(pages:pages.count,weak:weak,complex:complex) }

    // Inspect a single missing baseline between two wide rows of prose.
    static func recoverGaps(_ page:PDFPage, _ rows:[OCRLine]) -> [OCRLine] {
        var found = [OCRLine]()
        let wide = rows.filter { $0.rect[2] > 0.4 && $0.text.count > 30 }.sorted { $0.rect[1] < $1.rect[1] }
        for (a,b) in zip(wide,wide.dropFirst()) {
            let x=a.rect, y=b.rect, h=max(x[3],y[3])
            let gap=y[1]-x[1], middle=x[1]+gap/2+h/2
            guard gap > 1.75*h, gap < 2.65*h, abs(x[0]-y[0]) < 0.06,
                  !rows.contains(where:{ abs($0.rect[1]+$0.rect[3]/2-middle)<0.42*gap }),
                  found.count < 4 else { continue }
            let l=max(0,min(x[0],y[0])-0.025), t=middle-gap*0.34
            let r=min(1,max(x[0]+x[2],y[0]+y[2])+0.025), bottom=middle+gap*0.34
            guard let crop=Analysis.jpeg(page,width:2250,box:[l,t,r,bottom]) else {continue}
            let request=VNRecognizeTextRequest()
            request.recognitionLanguages=["en-US","zh-Hans"]
            request.recognitionLevel = .accurate
            try? VNImageRequestHandler(data:crop,options:[:]).perform([request])
            for item in request.results ?? [] {
                let box=item.boundingBox
                guard let word=item.topCandidates(1).first, word.confidence >= 0.6,
                      abs(box.midY-0.5)<0.23, box.width>0.16, word.string.filter(\.isLetter).count>=6,
                      !a.text.contains(word.string), !b.text.contains(word.string) else {continue}
                found.append(OCRLine(text:word.string,rect:[l+box.minX*(r-l),t+(1-box.maxY)*(bottom-t),box.width*(r-l),box.height*(bottom-t)]))
            }
        }
        var result=rows
        for line in found {
            let index=result.firstIndex { $0.rect[1]>line.rect[1] } ?? result.endIndex
            result.insert(line,at:index)
        }
        return result
    }

    static func inspect(_ paper:Paper,report:@MainActor (Int)->Void) async throws -> Scan {
        let file = paper.directory.appendingPathComponent("scan-v1.json")
        if let cached = try? JSONDecoder().decode(Scan.self,from:Data(contentsOf:file)), cached.pages.count == paper.pages, cached.pages.allSatisfy({ !$0.text.isEmpty }) {
            MetadataStore.supplement(paper,page:cached.pages.first)
            return cached
        }
        guard let pdf = PDFDocument(url:paper.original) else { throw ReaderError("无法打开原文。") }
        var scan = Scan()
        for i in 0..<paper.pages {
            try Task.checkCancellation()
            await report(i+1)
            guard let page = pdf.page(at:i) else { throw ReaderError("无法读取第 \(i+1) 页。") }
            autoreleasepool {
                let text = (page.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                let corrupt = ReadingPolicy.damaged(text)
                var parsed = ParsedPage(text:text)
                if corrupt || text.count < 100 {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.recognitionLanguages = ["zh-Hans","en-US"]
                    if let image = Analysis.jpeg(page,width:1700) {
                        try? VNImageRequestHandler(data:image,options:[:]).perform([request])
                    }
                    var lines = [OCRLine](), confidence = 0.0
                    for observation in request.results ?? [] {
                        guard let candidate = observation.topCandidates(1).first else { continue }
                        let box = observation.boundingBox
                        lines.append(OCRLine(text:candidate.string,rect:[box.minX,1-box.maxY,box.width,box.height]))
                        confidence += Double(candidate.confidence)
                    }
                    let observed = lines.count
                    lines = recoverGaps(page, lines)
                    let recovered = lines.map(\.text).joined(separator:"\n")
                    if !recovered.isEmpty && (corrupt || recovered.count > text.count) {
                        parsed = ParsedPage(text:recovered,ocr:lines)
                    }
                    if corrupt || parsed.text.count < 80 || confidence / Double(max(1,observed)) < 0.72 {
                        scan.weak += 1
                    }
                }
                let rows = parsed.text.split(separator:"\n")
                let symbols = parsed.text.unicodeScalars.filter { $0.properties.generalCategory == .mathSymbol }.count
                if symbols >= 40 || (rows.count > 40 && rows.filter({ $0.count < 12 }).count*2 > rows.count) {
                    scan.complex += 1
                }
                scan.pages.append(parsed)
            }
        }
        try Library.save(scan,to:file)
        MetadataStore.supplement(paper,page:scan.pages.first)
        return scan
    }
}

extension Paper {
    var layoutCache:URL { directory.appendingPathComponent("mineru-layout-3.0.9.json") }
}

extension Reader {
    func preparePages(_ paper:Paper,id:UUID,settings:Preferences) async throws -> [ParsedPage] {
        let scan = try await Scan.inspect(paper) { self.queue.report(id,"检查文字 \($0)/\(paper.pages)") }
        let choice = paper.checkpoint(id).appendingPathComponent("parser.json")
        var use = Library.load(choice,fallback:Optional<Bool>.none)
        let cache = paper.layoutCache
        var pages:[ParsedPage] = Library.load(cache,fallback:[])
        if use == nil {
            try Task.checkCancellation()
            use = false
            if settings.parserMode == .on || (settings.parserMode == .auto && scan.recommended) {
                queue.report(id,"准备高级文档解析")
                let reason = settings.parserMode == .on ? "已在设置中开启高级文档解析。" :
                    "共 \(paper.pages) 页，\(scan.weak) 页文字不足或识别不可靠，\(scan.complex) 页存在密集公式或碎片化排版。"
                if pages.count == paper.pages { use = true }
                else {
                    do { use = try await Components.shared.require(.miner,paper:paper,reason:reason) }
                    catch {
                        try Task.checkCancellation()
                        if settings.parserMode == .on || error is ReaderError && error.localizedDescription.hasPrefix("未安装") { throw error }
                        Journal.write("组件准备失败，继续基础解析 · " + error.localizedDescription)
                        use = false
                    }
                }
            }
            try Library.save(use,to:choice)
        }
        Journal.write("\(paper.id.prefix(8)) · 低质量页 \(scan.weak) · 复杂页 \(scan.complex) · MinerU \(use == true)")
        guard use == true else { return scan.pages }
        if pages.count != paper.pages {
            if EngineKind.miner.executable == nil || Components.shared.running[.miner] != nil {
                guard try await Components.shared.require(.miner,paper:paper,reason:"继续之前的高级文档解析任务。") else {
                    try Library.save(false,to:choice)
                    return scan.pages
                }
            }
            queue.report(id,"高级文档解析")
            let worker = Task.detached {
                try LocalEngine.run("MinerU",script:"parse_paper",id:id,work:paper.directory,
                                    arguments:[paper.original.path,String(paper.pages),cache.path],report:Journal.write)
            }
            do {
                try await withTaskCancellationHandler { try await worker.value } onCancel: {
                    worker.cancel()
                    LocalEngine.stop(id)
                }
                pages = try JSONDecoder().decode([ParsedPage].self,from:Data(contentsOf:cache))
                guard pages.count == paper.pages else { throw ReaderError("高级文档解析页数不匹配。") }
            } catch {
                try Task.checkCancellation()
                if settings.parserMode == .on { throw error }
                Journal.write("高级文档解析失败，改用基础解析 · \(error.localizedDescription)")
                try Library.save(false,to:choice)
                return scan.pages
            }
        }
        for i in pages.indices {
            let base = scan.pages[i]
            // Prefer a single set of line coordinates. Never overlay OCR on native text.
            let lines = base.ocr ?? (base.text.isEmpty ? pages[i].ocr : nil)
            pages[i] = ParsedPage(text:pages[i].text.isEmpty ? base.text : pages[i].text,
                                  ocr:lines,figures:pages[i].figures)
        }
        MetadataStore.supplement(paper,page:pages.first)
        return pages
    }
}
