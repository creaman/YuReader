import PDFKit

extension Reader {
    func showEvidence(_ topic:Int,part:Int,reference:Int,language:Int) {
        guard notes.indices.contains(topic), notes[topic].passages.indices.contains(part),
              let sources = notes[topic].passages[part].anchors, sources.indices.contains(reference) else { return }
        if language == 3 && !canSwitchLanguage { return }
        if language != 0 { markLocation() }
        if language == 3 {
            switchPDF(.chinese)
        } else if language == 2 { switchPDF(.original) }
        let original=sources[reference]
        let target=chinese ? translationMap?.resolve(original.quote ?? "",page:original.page) : nil
        // An original rectangle can guide scrolling, but cannot identify translated text.
        reveal(target ?? original,highlight:!chinese || target != nil)
        if chinese, target == nil, language != 0 {
            showNotice(original.rect == nil ? "已定位到译文对应页" : "已定位到译文大致位置，请核对原文",action:.back)
        } else if language != 0 {
            showNotice("第 \(original.page+1) 页",action:.back)
        }
    }

    func reveal(_ ref:Citation,highlight:Bool=true,exactLines:Bool=false) {
        let view = activePDF
        let translated = view === second
        guard let target = view.document?.page(at:ref.page) else { return }
        goActive(ref.page, fraction:max(0,CGFloat(ref.rect?[1] ?? 0)-0.025), in:view, record:false)
        find.clearMarks()
        view.highlightedSelections = nil
        let lines = Analysis.lines(target)
        var spans = [PDFSelection]()
        if !highlight { spans=[] }
        else if !translated || exactLines, lines.indices.contains(ref.start), lines.indices.contains(ref.end), ref.start <= ref.end {
            spans = Array(lines[ref.start...ref.end])
        } else if !translated, ref.start == -3, let r=ref.rect {
            let b=target.bounds(for:.cropBox)
            let box=CGRect(x:b.minX+r[0]*b.width,y:b.maxY-(r[1]+r[3])*b.height,width:r[2]*b.width,height:r[3]*b.height)
            if let selection=target.selection(for:box) { spans=[selection] }
        } else if translated, let r = ref.rect {
            let box = target.bounds(for:.cropBox)
            let area = CGRect(x:box.minX+r[0]*box.width,y:box.maxY-(r[1]+r[3])*box.height,
                              width:r[2]*box.width,height:r[3]*box.height)
            spans = lines.filter {
                let line = $0.bounds(for:target)
                return line.intersects(area) && abs(line.midY-area.midY) <= max(area.height/2,line.height)
            }
        }
        for line in spans { line.color = NSColor.systemBlue.withAlphaComponent(0.42) }
        view.highlightedSelections = spans
        if let first=spans.first {
            Task { @MainActor [weak view] in
                try? await Task.sleep(for:.seconds(3))
                if view?.highlightedSelections?.first === first {view?.highlightedSelections=nil}
            }
        }
        if view.documentView?.enclosingScrollView == nil { view.go(to:target); scheduleLayout() }
    }
}
