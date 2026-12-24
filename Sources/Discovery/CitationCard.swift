import SwiftUI
import PDFKit

final class LinkHover: NSView {
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect:bounds,xRadius:3,yRadius:3).fill()
    }
}

final class PDFLinkDelegate: NSObject, PDFViewDelegate {
    func pdfViewWillClick(onLink sender:PDFView, with url:URL) {
        MainActor.assumeIsolated { (sender as? AskPDFView)?.previewURL(url) }
    }
}

extension AskPDFView {
    // Translated PDFs frequently contain text URLs without link annotations.
    func previewURL(_ url:URL) {
        guard let window, let reader = citationReader, !reader.discovering else { return }
        let click = NSApp.currentEvent.flatMap { $0.window === window ? $0.locationInWindow : nil }
        let point = convert(click ?? window.mouseLocationOutsideOfEventStream,from:nil)
        activate?()
        highlights.dismiss()
        preview(PublicationReference.external(url),url:url,at:point,reader:reader)
    }

    func hoverCitation(at point:CGPoint) {
        guard let page = page(for:point,nearest:false), let canvas = documentView else {
            linkHover.removeFromSuperview()
            return
        }
        let p = convert(point,to:page)
        let entry = referenceEntry?.destination?.page === page ? referenceEntry : nil
        guard let box = page.annotations.first(where:{ $0.type == "Link" && $0.bounds.contains(p) })?.bounds
                ?? entry?.lines.first(where:{ $0.contains(p) }) else {
            linkHover.removeFromSuperview()
            return
        }
        linkHover.frame = canvas.convert(convert(box,from:page),from:self)
        if linkHover.superview !== canvas { canvas.addSubview(linkHover) }
        NSCursor.pointingHand.set()
    }

    private func follow(_ destination:PDFDestination, entry:PublicationReference?, reader:Reader) {
        guard let page = destination.page, page.document === document else { return }
        referenceEntry = entry
        reader.jump(to:page,at:destination.point,in:self,padding:0.12)
        guard let entry else { return }
        let marks = entry.lines.compactMap { page.selection(for:$0) }
        guard let first = marks.first else { return }
        for mark in marks { mark.color = NSColor.controlAccentColor.withAlphaComponent(0.32) }
        let prior = highlightedSelections ?? []
        highlightedSelections = prior + marks
        Task { @MainActor [weak self] in
            try? await Task.sleep(for:.seconds(2))
            guard let self, let current = self.highlightedSelections,
                  current.contains(where:{ $0 === first }) else { return }
            self.highlightedSelections = current.filter { mark in !marks.contains { $0 === mark } }
        }
    }

    func presentCitation(at point: CGPoint) -> Bool {
        guard let reader = citationReader, let page = page(for:point,nearest:false) else { return false }
        let location = convert(point,to:page)
        let link = page.annotations.first { $0.type == "Link" && $0.bounds.contains(location) }
        let entry = referenceEntry.flatMap { item in
            item.destination?.page === page && item.lines.contains(where:{ $0.contains(location) }) ? item : nil
        }
        let target = link?.destination ?? (link?.action as? PDFActionGoTo)?.destination
        let detected = link == nil ? PublicationReference.textURL(on:page,at:location) : nil
        let url = link?.url ?? (link?.action as? PDFActionURL)?.url ?? detected?.url
        var item: PublicationReference?
        if let link {
            item = PublicationReference.link(link)
        } else if let url {
            item = PublicationReference.external(url)
        } else {
            item = entry ?? PublicationReference.bibliography(on:page,at:location)
                ?? PublicationReference.plain(on:page,point:location)
        }
        guard item != nil || url != nil || target != nil else { return false }
        activate?()
        highlights.dismiss()
        linkHover.removeFromSuperview()
        if let target {
            follow(target,entry:item,reader:reader)
            return true
        }
        if let dest = item?.destination, let destPage = dest.page,
           destPage !== page || item?.lines.contains(where:{ $0.contains(location) }) != true {
            follow(dest,entry:item,reader:reader)
            return true
        }
        let line = entry?.lines.first { $0.contains(location) } ?? item?.lines.first { $0.contains(location) }
        let box = (link?.bounds ?? detected?.rect ?? line).map { convert($0,from:page) }
        preview(item,url:url,at:point,box:box,reader:reader)
        return true
    }

    private func preview(_ item:PublicationReference?,url:URL?,at point:CGPoint,box:CGRect?=nil,reader:Reader) {
        guard let host = window?.contentView else { return }
        citationPopover?.close()
        let visible = visibleRect
        let p = visible.contains(point) ? point : CGPoint(x:visible.midX,y:visible.midY)
        let height = min(32,max(14,box?.height ?? 18))
        let rect = CGRect(x:p.x-3,y:p.y-height/2,width:6,height:height)
        let anchor = host.convert(rect.intersection(visible),from:self)
        let upperSpace = host.isFlipped ? anchor.minY : host.bounds.height-anchor.maxY
        let lowerSpace = host.bounds.height-upperSpace-anchor.height
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = false
        let card = CitationCard(reader:reader,item:item,url:url,close:{ [weak popover] in popover?.close() })
        let controller = NSHostingController(rootView:card)
        let size = controller.sizeThatFits(in:CGSize(width:380,height:600))
        controller.sizingOptions = []
        controller.preferredContentSize = size
        controller.view.setFrameSize(size)
        popover.contentViewController = controller
        popover.contentSize = size
        citationPopover = popover
        let above:NSRectEdge = host.isFlipped ? .minY : .maxY
        let below:NSRectEdge = host.isFlipped ? .maxY : .minY
        popover.show(relativeTo:anchor,of:host,preferredEdge:lowerSpace >= upperSpace ? below : above)
    }
}

extension PublicationReference {
    var lookup: String? {
        if let arxiv { return arxiv }
        if let doi { return doi }
        guard title.count >= 10, title.count <= 220, text.contains(". "),
              title.split(whereSeparator:\.isWhitespace).count >= 3,
              !title.contains("://"), !title.contains("@"), !title.hasPrefix("In ") else { return nil }
        return title
    }
}

private struct CitationCard: View {
    let reader: Reader
    let item: PublicationReference?
    let url: URL?
    let close: () -> Void
    let local: [Paper]
    let cached: ArxivPaper?
    let summary: String?

    init(reader:Reader,item:PublicationReference?,url:URL?,close:@escaping ()->Void) {
        self.reader = reader
        self.item = item
        self.url = url
        self.close = close
        local = item?.local(in:reader) ?? []
        let session = reader.discovery
        let hit = item.flatMap { ref in
            (session.search.results + session.references.results + session.shelf.archive.latest(nil)).first { paper in
                if let id = ref.arxiv { return id.lowercased() == paper.id.lowercased() || id.lowercased() == paper.baseID }
                if let doi = ref.doi { return doi.lowercased() == paper.doi?.lowercased() }
                return PublicationReference.key(ref.title) == PublicationReference.key(paper.title)
            }
        }
        cached = hit
        summary = local.first.flatMap { (try? MetadataStore.load($0))?.abstract?.text } ?? hit?.abstract
    }

    private var web:URL? {
        guard let url, ["http","https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.host?.isEmpty == false else { return nil }
        return url
    }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            if let item {
                Label(local.isEmpty ? "参考文献":"论文库",systemImage:local.isEmpty ? "doc.text":"books.vertical")
                    .font(.callout).foregroundStyle(.secondary)
                if local.count > 1 {
                    Text("选择本地版本").font(.headline)
                    ScrollView {
                        VStack(alignment:.leading,spacing:12) {
                            ForEach(local) { paper in
                                Button { close(); reader.select(paper.id) } label: {
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(paper.title).lineLimit(2)
                                        if let info = reader.summaries[paper.id] {
                                            Text([info.caption,info.arxivID].compactMap{$0}.joined(separator:" · "))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(height:min(270,CGFloat(local.count)*68))
                } else {
                    Text(local.first?.title ?? cached?.title ?? item.title).font(.headline).lineLimit(4)
                    if let paper = local.first, let info = reader.summaries[paper.id] {
                        Text(info.caption).font(.callout).foregroundStyle(.secondary)
                    } else if let cached {
                        Text(cached.authors.joined(separator:", ")).lineLimit(2).foregroundStyle(.secondary)
                    }
                    if let body = summary ?? (item.text == item.title ? nil : item.text) {
                        Text(body).lineLimit(7).fixedSize(horizontal:false,vertical:true).lineSpacing(3).textSelection(.enabled)
                    }
                }
            } else if let url {
                Label(web?.host ?? "不支持的链接",systemImage:"globe").font(.headline).lineLimit(2)
                Text(url.absoluteString).font(.callout).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled)
            }
            HStack {
                if let web {
                    Button { close(); NSWorkspace.shared.open(web) } label: {
                        Label("在浏览器打开",systemImage:"arrow.up.right.square")
                    }.buttonStyle(.link).help(web.absoluteString)
                }
                Spacer()
                if local.count == 1, let paper = local.first {
                    Button("打开论文") { close(); reader.select(paper.id) }.buttonStyle(.borderedProminent)
                } else if local.isEmpty, let query = cached?.id ?? item?.lookup {
                    Button(cached == nil ? "在 arXiv 搜索":"在发现中查看") {
                        close()
                        reader.showDiscovery(reference:query,cached:cached)
                    }.buttonStyle(.borderedProminent)
                }
            }
        }.padding(16).frame(width:380,alignment:.leading).fixedSize(horizontal:false,vertical:true)
    }
}
