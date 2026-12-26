import SwiftUI

private final class PanelState:ObservableObject {
    @Published var choosing=false
    @Published var search=""
}

struct ChatSettings:View {
    @EnvironmentObject var reader:Reader
    @ObservedObject var chat:ChatSession
    @AppStorage("chat.range") var range=ChatRange.current.rawValue
    @AppStorage("chat.rank") var rank=EngineMode.auto.rawValue
    @AppStorage("chat.detail") var detail="标准"
    @AppStorage("chat.keep") var keep=true
    @AppStorage("chat.web") var web=false
    @AppStorage("chat.auto") var auto=false
    var body:some View {
        Section("知识库") {
            LabeledContent("已建立索引",value:"\(reader.indexedIDs.count) / \(reader.papers.count) 篇")
            Toggle("导入时加入知识库",isOn:$auto)
            Text("开启向量检索后，建立索引会向服务发送论文分块。").font(.caption).foregroundStyle(.secondary)
        }
        Section("问答") {
            SettingsChoice(title:"默认范围",value:range,selection:$range) {
                ForEach(ChatRange.allCases.filter{$0 != .compare},id:\.self){Text($0.rawValue).tag($0.rawValue)}
            }
            SettingsChoice(title:"语义重排",value:rank,selection:$rank) {
                ForEach(EngineMode.allCases,id:\.self){Text($0.rawValue).tag($0.rawValue)}
            }
            SettingsChoice(title:"回答详略",value:detail,selection:$detail) {
                ForEach(["简短","标准","详细"],id:\.self){Text($0)}
            }
            Toggle("允许 Crossref 学术搜索",isOn:$web)
                .onChange(of:web){ if !web {chat.online=false} }
            Text("每次对话需另行开启。仅发送输入的公开检索词。问答模型会收到问题、近期对话和相关证据。").font(.caption).foregroundStyle(.secondary)
        }
        Section("会话") {
            Toggle("在本机保存新对话",isOn:$keep)
            Button("清除全部会话…",role:.destructive) {
                if AppDialog.confirm("清除全部会话？", "本机保存的所有问答记录将永久删除。", action:"清除全部") {
                    chat.erase()
                }
            }.disabled(chat.busy)
        }
    }
}

struct ChatPanel:View {
    let titleBar: ChatSurface
    @EnvironmentObject var reader:Reader
    @ObservedObject var chat:ChatSession
    @StateObject private var ui=PanelState()
    @AppStorage("chat.web") var web=false
    @FocusState private var typing:Bool

    private var header:some View {
        HStack {
            if chat.back != nil {
                Button {
                    if let back=chat.back {reader.markLocation(); reader.restore(back)}
                    chat.back=nil
                } label:{Image(systemName:"arrow.uturn.backward")}.help("返回阅读位置")
            }
            Label("问答",systemImage:"sparkles").font(.headline)
                .frame(maxWidth:.infinity,alignment:.leading)
                .overlay {titleBar.padding(.vertical,-8)}
                .help("拖动以移动，双击恢复默认位置")
            Menu {
                Button("重命名…") {
                    let thread = chat.thread
                    if let title = AppDialog.input("重命名会话", detail:"修改会话标题不会改变问答内容。", placeholder:"会话标题", initial:thread.title),
                       chat.thread.id == thread.id {
                        chat.thread.title = title
                        chat.save()
                    }
                }.disabled(chat.thread.turns.isEmpty)
                Button("删除会话…",role:.destructive) {
                    let thread = chat.thread
                    if AppDialog.confirm("删除这条会话吗？", "此会话的问答记录将永久删除。", subtitle:"「\(thread.title)」", action:"删除") {
                        chat.erase(thread.id)
                    }
                }
                Divider()
                ForEach(chat.history){ item in Button(item.title){chat.change(item)} }
            } label:{Image(systemName:"clock.arrow.circlepath")}.menuStyle(.borderlessButton).fixedSize().disabled(chat.busy).help("会话历史")
            Button {chat.change(Conversation(range:chat.thread.range,ids:chat.thread.ids))} label:{Image(systemName:"plus")}.disabled(chat.busy).help("新建会话")
            Button {reader.asking=false} label:{Image(systemName:"xmark")}.help("关闭问答").keyboardShortcut(.cancelAction)
        }.buttonStyle(.borderless).padding(12)

    }

    private var picker:some View {
        VStack(alignment:.leading) {
            Text("选择 2～4 篇论文").font(.headline)
            TextField("搜索论文",text:$ui.search)
            List(reader.papers.filter{ui.search.isEmpty || $0.title.localizedStandardContains(ui.search)}) { p in
                HStack {
                    if p.indexed {
                        Toggle(p.title,isOn:Binding(get:{chat.thread.ids.contains(p.id)},set:{on in
                            var ids=chat.thread.ids
                            if on {ids.append(p.id)} else {ids.removeAll{$0==p.id}}
                            chat.change(Conversation(range:.compare,ids:ids))
                        })).disabled(chat.thread.ids.count>=4 && !chat.thread.ids.contains(p.id))
                    } else {
                        Text(p.title);Spacer()
                        Button("加入知识库"){reader.knowledgeAction(p)}.disabled(reader.activeStudy(p.id) != nil)
                    }
                }
            }
            Button("完成"){ui.choosing=false}.keyboardShortcut(.defaultAction)
        }.padding().frame(width:370,height:340)
    }
    private var toolbar:some View {
        HStack {
            Menu {
                ForEach(ChatRange.allCases,id:\.self){ scope in
                    Button(scope.rawValue) {
                        let ids=scope == .library ? []:reader.paper.map{[$0.id]} ?? []
                        chat.change(chat.history.first{$0.range==scope && $0.ids==ids} ?? Conversation(range:scope,ids:ids))
                        ui.choosing=scope == .compare
                    }.disabled(scope == .current && reader.current == nil)
                }
            } label: {Label(chat.thread.range.rawValue,systemImage:"books.vertical")}.menuStyle(.borderlessButton).fixedSize()
            Button {ui.choosing=true} label:{Image(systemName:"plus.circle")}.help("选择论文进行比较").popover(isPresented:$ui.choosing){picker}
            Spacer()
            if web && [.current,.library].contains(chat.thread.range) {
                Toggle(isOn:$chat.online){Label("联网",systemImage:"globe")}.toggleStyle(.button)
            }
        }.disabled(chat.busy)
    }

    private var input:some View {
        VStack(alignment:.leading,spacing:8) {
            toolbar
            if let id=reader.current, chat.thread.range == .current, chat.thread.ids != [id] {
                Button("切换到正在阅读的论文") {
                    let draft=chat.draft
                    chat.change(chat.history.first{$0.range == .current && $0.ids == [id]} ?? Conversation(range:.current,ids:[id]))
                    chat.draft=draft
                }.buttonStyle(.link).disabled(chat.busy)
            }
            if !chat.thread.ids.isEmpty {
                Text(chat.thread.ids.map{id in reader.papers.first{$0.id==id}?.title ?? "来源已删除"}.joined(separator:" · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if let section=chat.reading {
                HStack(spacing:6) {
                    Image(systemName:"text.book.closed")
                    Text("正在讨论 · "+section.chapter).lineLimit(1).help(section.hint)
                    Spacer()
                    Button {chat.reading=nil} label:{Image(systemName:"xmark.circle")}
                        .buttonStyle(.plain).disabled(chat.busy).help("移除阅读上下文")
                }.font(.caption).foregroundStyle(.secondary)
            }
            if let source=chat.focus {
                HStack {
                    Button {reader.returnToExcerpt(source)} label:{
                        Text((source.kind=="中文选区" ? "中文":"原文")+" · 第 \(source.page+1) 页 · "+source.excerpt)
                            .font(.caption).lineLimit(2).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain).help("返回引用位置")
                    Spacer()
                    Button {chat.focus=nil} label:{Image(systemName:"xmark.circle")}.disabled(chat.busy)
                }
            }
            if web && chat.online {TextField("发送给 Crossref 的公开检索词",text:$chat.keywords).disabled(chat.busy)}
            HStack(alignment:.bottom) {
                TextField("输入问题，或在 PDF 中选中文字提问",text:$chat.draft,axis:.vertical)
                    .lineLimit(1...3).focused($typing).disabled(chat.busy)
                    .onSubmit {chat.send(reader)}
                if chat.busy {
                    Button {chat.stop()} label:{Image(systemName:"stop.circle.fill")}.help("停止生成")
                } else {
                    Button {chat.send(reader)} label:{Image(systemName:"arrow.up.circle.fill").font(.title2)}
                        .disabled(chat.draft.isEmpty)
                }
            }.textFieldStyle(.plain).buttonStyle(.borderless)
        }.padding(12).background(.background,in:RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).stroke(.quaternary)).padding(12)
    }

    private var suggestions:some View {
        let current=chat.thread.ids.first==reader.current
        let active=chat.reading ?? chat.thread.turns.last?.reading
        let list=current ? (reader.deepNotes.isEmpty ? reader.briefNotes:reader.deepNotes):[]
        let questions=ReadingContext.suggestions(thread:chat.thread,context:active,notes:list,
                                                limit:chat.thread.turns.isEmpty ? 3:2)
        return VStack(alignment:.leading,spacing:8) {
            if !questions.isEmpty {
                Text(chat.reading != nil ? "关于这一节" : chat.thread.turns.isEmpty ? "从一个问题开始":"继续追问")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                ForEach(questions,id:\.self) { q in
                    Button {
                        chat.reading=ReadingContext.resolve(q,thread:chat.thread,notes:list,active:active)
                        chat.draft=q
                        typing=true
                    } label: {
                        HStack(alignment:.firstTextBaseline,spacing:6) {
                            Image(systemName:"arrow.up.left").font(.caption)
                            Text(q).multilineTextAlignment(.leading).lineLimit(3).fixedSize(horizontal:false,vertical:true)
                        }
                    }.buttonStyle(.link).help(q)
                }
            }
            if chat.thread.turns.isEmpty,let p=reader.paper,!p.indexed,current {
                Text("本文暂用文字层检索。加入知识库后可参与全库问答和比较。").font(.caption).foregroundStyle(.secondary)
                Button("加入知识库"){reader.knowledgeAction(p)}.buttonStyle(.link).disabled(reader.activeStudy(p.id) != nil)
            }
        }.disabled(chat.busy)
    }

    var body:some View {
        VStack(spacing:0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:16) {
                        ForEach(chat.thread.turns){turn in ChatBubble(turn:turn)}
                        if !chat.busy && chat.focus==nil && chat.draft.isEmpty {suggestions}
                        if chat.busy {
                            Text(chat.draft).bold()
                            HStack {ProgressView().controlSize(.small);Text(chat.status).foregroundStyle(.secondary)}
                            Text(chat.partial).textSelection(.enabled)
                        }
                        Color.clear.frame(height:1).id("end")
                    }.padding().frame(maxWidth:.infinity,alignment:.leading)
                }.onChange(of:chat.partial){proxy.scrollTo("end",anchor:.bottom)}
                .onChange(of:chat.thread.turns.count){proxy.scrollTo("end",anchor:.bottom)}
                .onChange(of:chat.busy){proxy.scrollTo("end",anchor:.bottom)}
                .onChange(of:chat.reading){proxy.scrollTo("end",anchor:.bottom);typing=reader.asking && !chat.busy}
                .onAppear{proxy.scrollTo("end",anchor:.bottom)}
            }
            if !chat.message.isEmpty {Text(chat.message).font(.caption).foregroundStyle(.secondary).padding(.horizontal)}
            input
        }.onChange(of:reader.asking) { typing=reader.asking && !chat.busy }
    }
}

struct ChatBubble:View {
    @EnvironmentObject var reader:Reader
    let turn:Conversation.Turn
        private struct Block {
        var text=""
        var rows=[[String]]()
    }
    private var blocks:[Block] {
        var values=[Block]()
        for line in turn.answer.components(separatedBy:.newlines) {
            let s=line.trimmingCharacters(in:.whitespaces)
            if s.hasPrefix("|"),s.hasSuffix("|"),s.count>2 {
                let cells=s.dropFirst().dropLast().split(separator:"|",omittingEmptySubsequences:false).map{$0.trimmingCharacters(in:.whitespaces)}
                if cells.allSatisfy({$0.allSatisfy{"-: ".contains($0)}}) {continue}
                if values.last?.rows.isEmpty != false {values.append(Block())}
                values[values.count-1].rows.append(cells)
            } else {
                if values.last?.rows.isEmpty != true {values.append(Block())}
                let content=s.replacingOccurrences(of:#"^#{1,6}\s+"#,with:"",options:.regularExpression)
                values[values.count-1].text+=content+"\n"
            }
        }
        return values.filter{!$0.rows.isEmpty || !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    }
    private var contents:some View {
        let parts=blocks
        return VStack(alignment:.leading,spacing:10) {
            ForEach(parts.indices,id:\.self){ idx in
                let part=parts[idx]
                if part.rows.isEmpty {
                    Text(rich(part.text.trimmingCharacters(in:.whitespacesAndNewlines)))
                } else {
                    ScrollView(.horizontal) {
                        Grid(alignment:.topLeading,horizontalSpacing:1,verticalSpacing:1) {
                            ForEach(part.rows.indices,id:\.self){ row in
                                GridRow {
                                    ForEach(part.rows[row].indices,id:\.self){ col in
                                        Text(rich(part.rows[row][col]))
                                            .font(row==0 ? .subheadline.bold():.subheadline)
                                            .frame(width:col==0 ? 100:180,alignment:.leading)
                                            .fixedSize(horizontal:false,vertical:true).padding(8)
                                            .background(Color.primary.opacity(row==0 ? 0.08:0.035))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    func rich(_ answer:String)->AttributedString {
        var output=AttributedString()
        func add(_ s:Substring) {
            output += (try? AttributedString(markdown:String(s),options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(String(s))
        }
        var start=answer.startIndex
        for m in answer.matches(of:#/\[([0-9]+)\]/#) {
            add(answer[start..<m.range.lowerBound])
            var ref=AttributedString(String(m.0))
            ref.link=URL(string:"yu-source://ref/"+m.1)
            if let n=Int(m.1),let item=turn.sources[n] {ref.toolTip=item.label+"\n"+item.excerpt}
            output+=ref
            start=m.range.upperBound
        }
        add(answer[start...])
        return output
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text(turn.question).font(.headline).padding(10).background(Color.accentColor.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
            contents.lineSpacing(4).textSelection(.enabled)
                .environment(\.openURL,OpenURLAction { url in
                    guard url.scheme=="yu-source",let id=Int(url.lastPathComponent),let ref=turn.sources[id] else {return .discarded}
                    if let web=ref.web {return .systemAction(web)}
                    reader.visit(ref,translated:reader.chinese && reader.papers.contains{$0.id==ref.document && $0.translated})
                    return .handled
                })
            if !turn.sources.isEmpty {
                DisclosureGroup("引用来源 · \(turn.sources.count)") {
                    ForEach(turn.sources.keys.sorted(),id:\.self){i in
                        if let ref=turn.sources[i] {
                            VStack(alignment:.leading,spacing:5) {
                                Text("[\(i)] "+ref.label).font(.subheadline.bold())
                                Text(ref.excerpt).lineLimit(4).foregroundStyle(.secondary).textSelection(.enabled)
                                if let web=ref.web {Link("查看网络来源",destination:web)}
                                else if let paper=reader.papers.first(where:{$0.id==ref.document}) {
                                    HStack {
                                        Button("原文"){reader.visit(ref,translated:false)}
                                        Button("中文"){reader.visit(ref,translated:true)}.disabled(!paper.translated)
                                        Button("复制引用"){copy(ref.label+"\n"+ref.excerpt)}
                                    }.buttonStyle(.link)
                                } else {Text("来源已删除")}
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,6)
                        }
                    }
                }
            }
            if !turn.notice.isEmpty {Text(turn.notice).foregroundStyle(.secondary)}
            HStack {
                Button("复制回答"){copy(turn.answer)}.buttonStyle(.link)
                Spacer()
                if turn.usage.count==4 {
                    Text(String(format:"%.1f 秒 · %d Token%@",turn.seconds,turn.usage[0]+turn.usage[1],turn.usage[3]>0 ? "（部分）":"")).foregroundStyle(.secondary)
                        .help(turn.stageSummary)
                }
            }.font(.caption)
            Divider()
        }
    }
    func copy(_ text:String) {NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string)}
}
