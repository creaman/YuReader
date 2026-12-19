import Foundation

struct ChatGeometry {
    enum Handle: CaseIterable {
        case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
    }

    let bounds: CGRect
    init(_ size: CGSize) {
        let inset = min(12, max(0, min(size.width, size.height) / 2))
        bounds = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
    }

    func layout(_ saved: CGRect?) -> CGRect {
        guard let r = saved, r.width > 0, r.height > 0, r.minX.isFinite, r.minY.isFinite,
              r.width.isFinite, r.height.isFinite else {
            // Keep the reading controls and the open search bar clear, even on reset.
            let width = min(bounds.width, min(420, max(360, (bounds.width * 0.34).rounded())))
            let top = min(44, max(0, bounds.height - 320))
            let room = bounds.height - top
            let height = min(room, max(320, min((bounds.height * 0.82).rounded(), room - 72)))
            return CGRect(x: bounds.maxX - width, y: bounds.minY + top, width: width, height: height)
        }
        let width = min(bounds.width, max(340, r.width))
        let height = min(bounds.height, max(320, r.height))
        return CGRect(x: min(max(bounds.minX, r.minX), bounds.maxX - width),
                      y: min(max(bounds.minY, r.minY), bounds.maxY - height),
                      width: width, height: height)
    }

    func drag(_ r: CGRect, by delta: CGSize, handle: Handle?) -> CGRect {
        guard let h = handle else { return layout(r.offsetBy(dx: delta.width, dy: delta.height)) }
        var (x, y, endX, endY) = (r.minX, r.minY, r.maxX, r.maxY)
        if [.left, .topLeft, .bottomLeft].contains(h) {
            x = max(bounds.minX, min(x + delta.width, endX - 340))
        }
        if [.right, .topRight, .bottomRight].contains(h) {
            endX = min(bounds.maxX, max(endX + delta.width, x + 340))
        }
        if [.top, .topLeft, .topRight].contains(h) {
            y = max(bounds.minY, min(y + delta.height, endY - 320))
        }
        if [.bottom, .bottomLeft, .bottomRight].contains(h) {
            endY = min(bounds.maxY, max(endY + delta.height, y + 320))
        }
        return CGRect(x: x, y: y, width: endX - x, height: endY - y)
    }
}
