import SwiftUI

struct ChatIndicator: View {
    @ObservedObject var chat: ChatSession
    let visible: Bool
    @StateObject private var badge = Badge()
    private final class Badge: ObservableObject { @Published var pending = false }

    var body: some View {
        Label("问答", systemImage: "bubble.left.and.bubble.right")
            .readingSelection(visible)
            .overlay(alignment: .topTrailing) {
                if !visible {
                    if chat.busy {
                        ProgressView().controlSize(.mini).offset(x: 8, y: -6)
                    } else if badge.pending {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6).offset(x: 5, y: -3)
                    }
                }
            }
            .onChange(of: visible) { if visible { badge.pending = false } }
            .onChange(of: chat.busy) { if !visible && !chat.busy { badge.pending = true } }
    }
}

struct SideChat: View {
    @EnvironmentObject private var reader: Reader
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("sideChat.frame") private var saved = Data()
    @StateObject private var motion = Motion()
    private final class Motion: ObservableObject {
        @Published var frame: CGRect?
        var origin: CGRect?
    }

    var body: some View {
        GeometryReader { proxy in
            let geometry = ChatGeometry(proxy.size)
            let stored = try? JSONDecoder().decode(CGRect.self, from: saved)
            let box = geometry.layout(motion.frame ?? stored)
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            ChatPanel(titleBar: surface(nil, box, geometry), chat: reader.chat)
                .frame(width: box.width, height: box.height)
                .background(.regularMaterial)
                .clipShape(shape)
                .overlay(shape.strokeBorder(.quaternary))
                .shadow(color: .black.opacity(0.17), radius: 14, y: 5)
                .overlay {
                    ForEach(ChatGeometry.Handle.allCases, id: \.self) { handle in
                        let area = handle.area(box.size)
                        surface(handle, box, geometry)
                            .frame(width: area.width, height: area.height)
                            .position(x: area.midX, y: area.midY)
                    }
                }
                .disabled(!reader.asking)
                .allowsHitTesting(reader.asking)
                .accessibilityHidden(!reader.asking)
                .offset(x: box.minX, y: box.minY)
                .offset(x: reader.asking || reduceMotion || stored != nil ? 0 : box.width + 24)
                .opacity(reader.asking ? 1 : 0)
                .animation(.easeOut(duration: reduceMotion ? 0 : 0.2), value: reader.asking)
        }
    }

    private func surface(_ handle: ChatGeometry.Handle?, _ box: CGRect, _ geometry: ChatGeometry) -> ChatSurface {
        ChatSurface(handle: handle, reset: {
            motion.frame = nil
            motion.origin = nil
            saved = Data()
        }, update: { delta, ended in
            let origin = motion.origin ?? box
            let rect = geometry.drag(origin, by: delta, handle: handle)
            if ended {
                if rect != origin, let data = try? JSONEncoder().encode(rect) { saved = data }
                motion.frame = nil
                motion.origin = nil
            } else {
                motion.origin = origin
                motion.frame = rect
            }
        })
    }
}

private extension ChatGeometry.Handle {
    func area(_ size: CGSize) -> CGRect {
        let w = size.width, h = size.height
        switch self {
        case .left, .right:
            return CGRect(x: self == .left ? -3 : w-4, y: 16, width: 7, height: max(0,h-32))
        case .top, .bottom:
            return CGRect(x: 16, y: self == .top ? -3 : h-4, width: max(0,w-32), height: 7)
        default:
            return CGRect(x: self == .topLeft || self == .bottomLeft ? 0 : w-16,
                          y: self == .topLeft || self == .topRight ? 0 : h-16, width: 16, height: 16)
        }
    }
}

// Window coordinates stay stable while the panel moves under the pointer.
struct ChatSurface: NSViewRepresentable {
    let handle: ChatGeometry.Handle?
    let reset: () -> Void
    let update: (CGSize, Bool) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.actions = self }

    final class Surface: NSView {
        var actions: ChatSurface?
        private var origin: CGPoint?
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() {
            let cursor: NSCursor
            switch actions?.handle {
            case nil: cursor = .openHand
            case .left, .right: cursor = .resizeLeftRight
            case .top, .bottom: cursor = .resizeUpDown
            default: cursor = .crosshair
            }
            addCursorRect(bounds, cursor: cursor)
        }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 && actions?.handle == nil {
                origin = nil
                actions?.reset()
            } else { origin = event.locationInWindow }
        }
        override func mouseDragged(with event: NSEvent) { track(event, ended: false) }
        override func mouseUp(with event: NSEvent) { track(event, ended: true); origin = nil }
        private func track(_ event: NSEvent, ended: Bool) {
            guard let origin else { return }
            let point = event.locationInWindow
            actions?.update(CGSize(width: point.x-origin.x, height: origin.y-point.y), ended)
        }
    }
}
