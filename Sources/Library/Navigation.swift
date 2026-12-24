import SwiftUI
import PDFKit

extension Reader {
    func scheduleLayout() {
        guard !layoutPending else { return }
        layoutPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutPending = false
            self.layoutPDFs()
        }
    }
    private func pageMetrics(_ view:PDFView,_ target:PDFPage,_ index:Int)->(CGFloat,CGFloat) {
        let rect=target.bounds(for:view.displayBox)
        let width=target.rotation%180==0 ? rect.width:rect.height
        var height=target.rotation % 180 == 0 ? rect.height:rect.width
        var fullWidth=width
        if spread {
            let paired=index ^ 1
            let neighbor=paired < (view.document?.pageCount ?? 0) ? view.document?.page(at:paired):nil
            let size=neighbor?.bounds(for:view.displayBox) ?? rect
            let rotated=(neighbor?.rotation ?? target.rotation)%180 != 0
            fullWidth += rotated ? size.height:size.width
            height=max(height,rotated ? size.width:size.height)
        }
        let fit=(view.bounds.width-24-(spread ? 12:0))/fullWidth
        return (fit,height)
    }

    func relativeScale(_ view:PDFView,_ page:PDFPage)->CGFloat {
        guard let doc=view.document,view.bounds.width>40 else {return zoom}
        let fit=pageMetrics(view,page,doc.index(for:page)).0
        return fit>0 ? min(5,max(0.4,view.scaleFactor/fit)):zoom
    }

    func layoutPDFs() {
        guard !discovering, !moving else { return }
        moving = true
        defer { moving = false }
        for view in dual ? [pdf,second] : [pdf] {
            let index=dual && !synced && view === second ? otherPosition?.page ?? page:page
            guard view.bounds.width > 40, let target = view.document?.page(at:index) else { continue }
            let rect = target.bounds(for:view.displayBox)
            let width = target.rotation % 180 == 0 ? rect.width : rect.height
            guard width > 0 else { continue }
            let mode:PDFDisplayMode=spread ? .twoUpContinuous:.singlePageContinuous
            if view.displayMode != mode {
                view.displaysAsBook=false
                view.displayMode=mode
            }
            let (fit,height)=pageMetrics(view,target,index)
            let scale=fitPage ? min(fit,max(1,view.bounds.height-24)/max(1,height)):fit*zoom
            view.minScaleFactor = min(0.15,scale)
            view.maxScaleFactor = max(8,scale)
            if abs(view.scaleFactor - scale) > 0.0001 { view.scaleFactor = scale }
            view.layoutDocumentView()
            observeScroll(view)
            align(view)
        }
    }

    func observeScroll(_ view:PDFView) {
        guard let clip = view.documentView?.enclosingScrollView?.contentView else { return }
        let id = ObjectIdentifier(view)
        if let old = clips[id] { NotificationCenter.default.removeObserver(old) }
        clip.postsBoundsChangedNotifications = true
        clips[id] = NotificationCenter.default.addObserver(forName:NSView.boundsDidChangeNotification,object:clip,queue:.main) { [weak self, weak view] _ in
            MainActor.assumeIsolated {
                guard let self, let view else { return }
                self.didScroll(view)
            }
        }
    }

    // Measure from the physical top of the visible PDF, independently of page dimensions.
    func position(in view:PDFView) -> (page:Int,fraction:CGFloat)? {
        guard let doc = view.document else { return nil }
        let point = NSPoint(x:view.bounds.width*(view.displayMode == .twoUpContinuous ? 0.25:0.5),y:view.isFlipped ? view.bounds.minY+16 : view.bounds.maxY-16)
        guard let target = view.page(for:point,nearest:true) else { return nil }
        let index = doc.index(for:target)
        let rect = view.convert(target.bounds(for:view.displayBox),from:target)
        guard index != NSNotFound, rect.height > 0 else { return nil }
        let offset = view.isFlipped ? point.y-rect.minY : rect.maxY-point.y
        // PDFKit can return the preceding page at a continuous page break.
        // The gap belongs to the next page once the preceding content ends.
        if offset >= rect.height, view.displayMode == .singlePageContinuous,
           index + 1 < doc.pageCount, let next = doc.page(at:index+1) {
            let frame = view.convert(next.bounds(for:view.displayBox),from:next)
            let top = view.isFlipped ? point.y-frame.minY : frame.maxY-point.y
            if frame.height > 0, top < frame.height {
                return (index+1,max(0,top/frame.height))
            }
        }
        return (index,min(1,max(0,offset/rect.height)))
    }

    func align(_ view:PDFView) {
        let position=dual && !synced && view === second ? otherPosition:nil
        guard let target = view.document?.page(at:position?.page ?? anchor.page),
              let scroll = view.documentView?.enclosingScrollView else { return }
        let clip = scroll.contentView
        let rect = clip.convert(view.convert(target.bounds(for:view.displayBox),from:target),from:view)
        guard rect.height > 0 else { return }
        let fraction=dual && synced && view !== activePDF ? mappedFraction(anchor.fraction,page:anchor.page,reverse:rightActive) : (position?.fraction ?? anchor.fraction)
        // Inset half a point at the page boundary to avoid rounding onto the preceding page.
        let offset = fraction * rect.height - (fraction == 0 ? 15.5 : 16)
        var proposed = clip.bounds
        proposed.origin.y = clip.isFlipped ? rect.minY+offset : rect.maxY-offset-proposed.height
        let origin = clip.constrainBoundsRect(proposed).origin
        if abs(origin.y-clip.bounds.minY) > 0.1 {
            clip.scroll(to:origin)
            scroll.reflectScrolledClipView(clip)
        }
    }

    func didScroll(_ view:PDFView) {
        (view as? AskPDFView)?.citationPopover?.close()
        (view as? AskPDFView)?.highlights.didScroll()
        guard (view as? AskPDFView)?.resizing != true else {return}
        guard !discovering, !moving, !layoutPending, view === pdf || (dual && view === second), let pos = position(in:view) else { return }
        if dual && view !== activePDF && synced {return}
        if case .back = notice?.action, abs(pos.fraction-anchor.fraction)>0.04 || pos.page != page {notice=nil}
        if dual && !synced && view === second {
            if otherPosition?.page != pos.page {recordReading()}
            otherPosition=PDFPosition(page:pos.page,fraction:pos.fraction)
            remember(delayed:true)
            return
        }
        moving = true
        defer { moving = false }
        if !fitPage,let current=view.document?.page(at:pos.page) {
            zoom=relativeScale(view,current)
        }
        anchor = pos
        let changed = page != pos.page
        if changed {
            recordReading()
            page = pos.page
            view.highlightedSelections = nil
        }
        remember(delayed:true)
        guard synced else { return }
        if dual { align(view === pdf ? second : pdf) }
    }
}

extension Reader {
    func jump(to target:PDFPage,at point:CGPoint,in view:PDFView,padding:CGFloat,record:Bool=true) {
        guard let doc=view.document,target.document===doc else {return}
        let rect=view.convert(target.bounds(for:view.displayBox),from:target)
        let y=view.convert(point,from:target).y
        let offset=view.isFlipped ? y-rect.minY:rect.maxY-y
        let fraction=(offset-padding*view.bounds.height)/max(1,rect.height)
        goActive(doc.index(for:target),fraction:fraction.isFinite ? fraction:0,in:view,record:record)
    }
    func goActive(_ index:Int,fraction:CGFloat=0,in target:PDFView?=nil,record:Bool=true) {
        let view=target ?? activePDF
        guard let doc=view.document,(0..<doc.pageCount).contains(index) else {return}
        if record {markLocation()}
        activate(view)
        recordReading()
        if dual && rightActive && !synced {
            moving=true
            otherPosition=PDFPosition(page:index,fraction:min(1,max(0,fraction)))
            align(second)
            moving=false
            remember()
        } else {
            go(index,fraction:fraction,record:false)
            if dual && rightActive {align(sourceView)}
        }
    }

    // Interpolate only within an unambiguous monotonic run of verified paragraph pairs.
    func mappedFraction(_ fraction:CGFloat,page:Int,reverse:Bool)->CGFloat {
        guard let map=translationMap,map.pages.indices.contains(page) else {return fraction}
        var low=(0.0,0.0),high=(1.0,1.0)
        for pair in map.pages[page] {
            let a=reverse ? pair.target:pair.source,b=reverse ? pair.source:pair.target
            guard a.count==4,b.count==4,a[3]>a[1],b[3]>b[1] else {continue}
            let x=(a[1]+a[3])/2,y=(b[1]+b[3])/2
            guard x>0,x<1,y>0,y<1,abs(x-y)<0.15 else {continue}
            if x<=fraction && x>low.0 {low=(x,y)}
            if x>fraction && x<high.0 {high=(x,y)}
        }
        guard high.1>low.1 else {return fraction}
        return low.1+(fraction-low.0)*(high.1-low.1)/(high.0-low.0)
    }
}
