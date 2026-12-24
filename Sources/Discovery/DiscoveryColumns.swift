import SwiftUI

struct DiscoveryColumns<Results:View,Detail:View>: View {
    @AppStorage("discovery.listWidth") private var preferred = 320.0
    @GestureState private var drag: CGFloat = 0
    @ViewBuilder let results: () -> Results
    @ViewBuilder let detail: () -> Detail

    static func width(_ requested:CGFloat, available:CGFloat) -> CGFloat {
        min(max(250,requested),max(0,min(available * 0.55,available - 381)))
    }

    var body: some View {
        GeometryReader { proxy in
            let available = proxy.size.width
            let start = Self.width(preferred,available:available)
            let width = Self.width(start + drag,available:available)
            HStack(spacing:0) {
                results()
                    .frame(width:width).frame(maxHeight:.infinity,alignment:.top)
                    .background(Color(nsColor:.textBackgroundColor))
                Divider()
                detail().frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            .overlay(alignment:.leading) {
                Color.clear.frame(width:10).contentShape(Rectangle())
                    .background(ResizeCursor())
                    .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
                        .updating($drag) { value,offset,_ in offset = value.translation.width }
                        .onEnded { preferred = Self.width(start + $0.translation.width,available:available) })
                    .onTapGesture(count:2) { preferred = 320 }
                    .help("拖动调整列表宽度，双击复位")
                    .accessibilityElement().accessibilityLabel("论文列表宽度")
                    .accessibilityAdjustableAction { direction in
                        preferred = Self.width(start + (direction == .increment ? 12 : -12),available:available)
                    }
                    .offset(x:width-5)
            }
        }
    }
}

struct DiscoveryIcon: View {
    let symbol: String
    var body: some View {
        Image(systemName:symbol).font(.system(size:14,weight:.regular))
            .foregroundStyle(Color(nsColor:.secondaryLabelColor)).frame(width:24,height:28).contentShape(Rectangle())
    }
}

struct DiscoveryListBar<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing:8) { content() }
            .padding(.horizontal,12).frame(height:44)
        Divider()
    }
}

struct DiscoveryMore: View {
    let error:String
    let loading:Bool
    let action:()->Void
    var body: some View {
        VStack(spacing:2) {
          if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red).lineLimit(2).help(error) }
          Button(action:action) {
            HStack(spacing:6) {
                if loading { ProgressView().controlSize(.small) }
                Text(loading ? "停止加载":error.isEmpty ? "加载更多":"重试")
            }.frame(maxWidth:.infinity,minHeight:34).contentShape(Rectangle())
          }.buttonStyle(.link)
        }
    }
}

struct DiscoveryList: View {
    let papers:[ArxivPaper]
    @Binding var selected:String?
    var updated = false
    var unread: ((ArxivPaper) -> Bool)?
    var more: DiscoveryMore?

    var body: some View {
        List(selection:$selected) {
          ForEach(papers) { paper in
            VStack(alignment:.leading,spacing:5) {
                Text(paper.title).font(.headline).lineLimit(3)
                Text(paper.authors.joined(separator:", ")).foregroundStyle(.secondary).lineLimit(1)
                Text(paper.category+"  ·  "+(updated ? paper.updated : paper.published))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(.vertical,7).padding(.horizontal,5)
            .overlay(alignment:.topLeading) {
                if unread?(paper) == true {
                    Circle().fill(Color.blue).frame(width:6,height:6).offset(x:-5,y:12)
                }
            }
            .tag(paper.id)
          }
          if let more { more.selectionDisabled().listRowSeparator(.hidden) }
        }.listStyle(.inset).scrollContentBackground(.hidden)
    }
}
