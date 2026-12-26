import SwiftUI

private final class SwitchModel:ObservableObject {
    @Published var query=""
    @Published var cursor=0
    @Published var hover:String?
}

struct QuickSwitch:View {
    @EnvironmentObject var reader:Reader
    @StateObject private var model=SwitchModel()
    var body:some View {
        let results=reader.quickResults(model.query)
        VStack(spacing:0) {
            SwitchSearch(text:$model.query,move:{ offset in
                model.cursor=max(0,min(results.count-1,model.cursor+offset))
            },open:{
                if results.indices.contains(model.cursor) {reader.quickOpen(results[model.cursor])}
            },cancel:{reader.switching=false})
            .frame(height:30).padding(15)
            Divider()
            VStack(spacing:0) {
                HStack {
                    Text(model.query.isEmpty && !reader.browser.recent.isEmpty ? "最近阅读":"全部论文")
                    Spacer()
                    Text("\(results.count) 篇")
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,20).padding(.vertical,8)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:2) {
                            ForEach(results) { item in
                                let active=results.indices.contains(model.cursor) && results[model.cursor].id==item.id
                                Button {reader.quickOpen(item)} label:{
                                    HStack(spacing:12) {
                                        Image(systemName:"doc.text").foregroundStyle(.secondary)
                                        VStack(alignment:.leading,spacing:3) {
                                            Text(item.title).lineLimit(1)
                                            Text(reader.summaries[item.id]?.caption ?? "\(item.pages) 页")
                                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                        if item.id==reader.current {Image(systemName:"book").foregroundStyle(.secondary).help("正在阅读")}
                                        if active {Image(systemName:"return").foregroundStyle(.secondary)}
                                    }.padding(.horizontal,12).frame(height:48).contentShape(Rectangle())
                                    .background(active ? Color.accentColor.opacity(0.16) :
                                        Color.primary.opacity(model.hover==item.id ? 0.05:0),in:RoundedRectangle(cornerRadius:8))
                                }.buttonStyle(.plain).id(item.id).help(item.title)
                                .onHover {model.hover=$0 ? item.id:nil}
                            }
                        }.padding(.horizontal,8)
                    }.overlay {
                        if results.isEmpty {
                            VStack(spacing:8) {
                                Image(systemName:"magnifyingglass").font(.title)
                                Text("没有匹配的论文")
                            }.foregroundStyle(.secondary)
                        }
                    }.onChange(of:model.cursor) {
                        if results.indices.contains(model.cursor) {proxy.scrollTo(results[model.cursor].id)}
                    }.onChange(of:model.query) {
                        model.cursor=0
                        model.hover=nil
                        if let first=results.first {proxy.scrollTo(first.id,anchor:.top)}
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            Divider()
            HStack(spacing:16) {
                Group {
                    Text("↑ ↓  选择")
                    Text("↩  打开")
                }.opacity(results.isEmpty ? 0.45:1)
                Spacer()
                Button("Esc  取消"){reader.switching=false}.buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,18).padding(.vertical,10)
        }.frame(width:540,height:430)
    }
}

private final class SwitchField:NSSearchField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {return}
        DispatchQueue.main.async { [weak self] in
            guard let field=self,let window=field.window else {return}
            window.makeFirstResponder(field)
        }
    }
}

private struct SwitchSearch:NSViewRepresentable {
    @Binding var text:String
    let move:(Int)->Void
    let open,cancel:()->Void
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeNSView(context:Context)->NSSearchField {
        let field=SwitchField()
        field.placeholderString="搜索全部论文、作者、DOI 或 arXiv"
        field.controlSize = .large
        field.delegate=context.coordinator
        field.focusRingType = .none
        return field
    }
    func updateNSView(_ field:NSSearchField,context:Context) {
        context.coordinator.owner=self
    }
    final class Coordinator:NSObject,NSSearchFieldDelegate {
        var owner:SwitchSearch
        init(_ owner:SwitchSearch){self.owner=owner}
        func controlTextDidChange(_ notification:Notification) {
            guard let field=notification.object as? NSSearchField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else {return}
            owner.text=field.stringValue
        }
        func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool {
            guard !textView.hasMarkedText() else {return false}
            switch command {
            case #selector(NSResponder.moveDown(_:)):owner.move(1)
            case #selector(NSResponder.moveUp(_:)):owner.move(-1)
            case #selector(NSResponder.insertNewline(_:)):owner.open()
            case #selector(NSResponder.cancelOperation(_:)):owner.cancel()
            default:return false
            }
            return true
        }
    }
}
