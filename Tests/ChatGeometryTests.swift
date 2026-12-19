import Foundation

@main struct ChatGeometryTests {
    static func main() throws {
        let g = ChatGeometry(CGSize(width: 1200, height: 800))
        let initial = g.layout(nil)
        for size in [CGSize(width:990,height:558), CGSize(width:1250,height:728), CGSize(width:1920,height:998)] {
            let panel=ChatGeometry(size).layout(nil)
            precondition(panel.minY>=52 && panel.maxY<=size.height-80)
            precondition((360...420).contains(panel.width) && panel.maxX==size.width-12)
        }
        let near = g.drag(initial, by: CGSize(width: -6, height: 0), handle: nil)
        precondition(near.minX == initial.minX-6)
        let box = CGRect(x: 350, y: 120, width: 450, height: 440)
        let saved = try JSONEncoder().encode(box)
        let restored = try JSONDecoder().decode(CGRect.self, from: saved)
        let small = ChatGeometry(CGSize(width: 390, height: 360))
        precondition(small.layout(restored) == small.bounds)
        precondition(g.layout(restored) == box)
        precondition(g.layout(.zero) == initial)
        for h in ChatGeometry.Handle.allCases {
            let r = g.drag(box, by: CGSize(width: 15, height: 18), handle: h)
            precondition(r.minX == ([.left,.topLeft,.bottomLeft].contains(h) ? 365 : 350))
            precondition(r.minY == ([.top,.topLeft,.topRight].contains(h) ? 138 : 120))
            precondition(r.maxX == ([.right,.topRight,.bottomRight].contains(h) ? 815 : 800))
            precondition(r.maxY == ([.bottom,.bottomLeft,.bottomRight].contains(h) ? 578 : 560))
            for d in [-2000,2000] {
                let delta = CGSize(width: d, height: d)
                let rect = g.drag(box, by: delta, handle: h)
                precondition(g.bounds.contains(rect) && rect.width >= 340 && rect.height >= 320)
                precondition(g.bounds.contains(g.drag(box, by: delta, handle: nil)))
            }
        }
        print("PASS SideChat layout, eight handles, bounds and persistence")
    }
}
