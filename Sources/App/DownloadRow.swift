import AppKit

// Draw the format mark inside the row, independent of the system menu icon column.
enum DownloadFormat: Int, CaseIterable {
    case original, chinese, quick, deep
    var html:Bool { self == .quick || self == .deep }
    var title:String {
        switch self {
        case .original: return "原文"
        case .chinese: return "中文译文"
        case .quick: return "速读"
        case .deep: return "精读"
        }
    }
    func filename(_ title:String)->String {
        let name=title.replacingOccurrences(of:"/",with:"-")
        return name+(self == .original ? "":" - "+self.title)+(html ? ".html":".pdf")
    }

    @MainActor func draw(in bounds:NSRect, enabled:Bool, highlighted:Bool, dark:Bool) {
        let active = enabled && highlighted
        let foreground = enabled ? NSColor.labelColor : NSColor.disabledControlTextColor
        let ink:NSColor = active ? .selectedMenuItemTextColor : foreground
        if active {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect:bounds.insetBy(dx:4,dy:1),xRadius:5,yRadius:5).fill()
        }
        let iconBox = NSRect(x:bounds.minX+13,y:bounds.midY-10,width:22,height:20)
        if html {
            let globe = NSBezierPath(ovalIn:iconBox.insetBy(dx:3,dy:2))
            globe.appendOval(in:iconBox.insetBy(dx:7.5,dy:2))
            for offset in [-2.8,2.8] {
                globe.move(to:NSPoint(x:iconBox.midX-7.5,y:iconBox.midY+offset))
                globe.line(to:NSPoint(x:iconBox.midX+7.5,y:iconBox.midY+offset))
            }
            ink.setStroke()
            globe.lineWidth = 1.15
            globe.stroke()
        } else {
            let box = iconBox.insetBy(dx:4,dy:1)
            let paper = NSBezierPath()
            paper.move(to:NSPoint(x:box.minX,y:box.minY+1))
            paper.line(to:NSPoint(x:box.minX,y:box.maxY))
            paper.line(to:NSPoint(x:box.maxX-5,y:box.maxY))
            paper.line(to:NSPoint(x:box.maxX,y:box.maxY-5))
            paper.line(to:NSPoint(x:box.maxX,y:box.minY+1))
            paper.close()
            paper.move(to:NSPoint(x:box.maxX-5,y:box.maxY))
            paper.line(to:NSPoint(x:box.maxX-5,y:box.maxY-5))
            paper.line(to:NSPoint(x:box.maxX,y:box.maxY-5))
            paper.lineJoinStyle = .round
            paper.lineWidth = 1.2
            ink.setStroke()
            paper.stroke()
            let badge = NSRect(x:iconBox.minX+1,y:box.minY,width:20,height:10)
            ink.setFill()
            NSBezierPath(roundedRect:badge,xRadius:2,yRadius:2).fill()
            let pdf = NSAttributedString(string:"PDF",attributes:[
                .font:NSFont.systemFont(ofSize:8,weight:.bold),
                .foregroundColor:active ? NSColor.selectedContentBackgroundColor : NSColor(white:dark ? 0.12 : 1,alpha:1)
            ])
            pdf.draw(at:NSPoint(x:badge.midX-pdf.size().width/2,y:badge.midY-pdf.size().height/2))
        }
        let text = NSAttributedString(string:title,attributes:[.font:NSFont.menuFont(ofSize:0),.foregroundColor:ink])
        text.draw(at:NSPoint(x:bounds.minX+43,y:bounds.midY-text.size().height/2))
    }
}

@MainActor final class DownloadRow: NSView {
    let format: DownloadFormat
    init(_ format:DownloadFormat) {
        self.format = format
        super.init(frame:NSRect(x:0,y:0,width:148,height:30))
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(format.title + (format.html ? " HTML" : " PDF"))
    }
    required init?(coder:NSCoder) { nil }

    override func draw(_ dirtyRect:NSRect) {
        guard let item = enclosingMenuItem else { return }
        let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        format.draw(in:bounds,enabled:item.isEnabled,highlighted:item.isHighlighted,dark:dark)
    }

    override func mouseUp(with event:NSEvent) {
        guard bounds.contains(convert(event.locationInWindow,from:nil)) else { return }
        _ = accessibilityPerformPress()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let item = enclosingMenuItem, item.isEnabled, let menu = item.menu,
              let index = menu.items.firstIndex(of:item) else { return false }
        menu.performActionForItem(at:index)
        menu.cancelTracking()
        return true
    }
}
