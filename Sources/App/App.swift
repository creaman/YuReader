import SwiftUI
import PDFKit

@MainActor final class AppLifecycle: NSObject, NSApplicationDelegate {
    weak var reader: Reader?
    weak var queue: JobQueue?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if reader?.transferring == true {return .terminateCancel}
        let components = Components.shared
        guard (queue?.count ?? 0) > 0 || !components.running.isEmpty else { return .terminateNow }
        queue?.suspend()
        components.stopAll()
        Task {
            for _ in 0..<100 where (self.queue?.runningCount ?? 0) > 0 || !components.running.isEmpty {
                try? await Task.sleep(nanoseconds:100_000_000)
            }
            sender.reply(toApplicationShouldTerminate:true)
        }
        return .terminateLater
    }
}

private enum AppearanceMode: String, CaseIterable {
    case auto, light, dark
    var label: String {
        switch self { case .auto: "跟随系统"; case .light: "浅色"; case .dark: "深色" }
    }
    var icon: String {
        switch self { case .auto: "circle.lefthalf.filled"; case .light: "sun.max"; case .dark: "moon" }
    }
    @MainActor func apply() {
        switch self {
        case .auto: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named:.aqua)
        case .dark: NSApp.appearance = NSAppearance(named:.darkAqua)
        }
    }
}

private let appName = Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "YuReader"

@main struct YuReaderApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle
    @StateObject private var reader = Reader()
    @AppStorage("appearance") private var appearance = AppearanceMode.auto
    var body: some Scene {
        Window(appName, id: "reader") {
            Workspace().environmentObject(reader)
                .frame(minWidth: 990, minHeight: 610)
                .onAppear { lifecycle.queue = reader.queue; lifecycle.reader = reader }
                .onChange(of:appearance, initial:true) { appearance.apply() }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willResignActiveNotification)) { _ in reader.remember() }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in reader.remember() }
                .onOpenURL { reader.add($0) }
        }.defaultSize(width: 1380, height: 890)
        .commands {
            CommandGroup(after:.textEditing) {
                Button("查找…"){
                    if HelpView.isActive {HelpView.focusSearch()}
                    else {reader.showFind()}
                }.keyboardShortcut("f")
                Button("下一处匹配"){if !HelpView.isActive {reader.findNext(1)}}.keyboardShortcut("g")
                Button("上一处匹配"){if !HelpView.isActive {reader.findNext(-1)}}.keyboardShortcut("G",modifiers:[.command,.shift])
            }
            CommandGroup(after:.sidebar) {
                Button("快速切换论文…") {
                    guard !HelpView.isActive,reader.infoDraft==nil else {return}
                    reader.switching.toggle()
                }.keyboardShortcut("k")
                Button("定位当前论文") {if !HelpView.isActive {reader.locateCurrent()}}.keyboardShortcut("l")
            }
            CommandGroup(replacing: .newItem) {
                Button("导入 PDF…") { reader.choose() }.keyboardShortcut("o")
                Button("论文信息…") {
                    guard !HelpView.isActive,reader.infoDraft==nil else {return}
                    if let paper=reader.paper {reader.openInfo(paper)}
                    else {reader.showNotice("请先打开一篇论文")}
                }.keyboardShortcut("i")
            }
        }
        Window("柚读使用帮助",id:"help") { HelpView().frame(minWidth:420,minHeight:380) }
            .defaultSize(width:850,height:660)
        Settings { ModelSettings().environmentObject(reader) }
            .commands { HelpCommands() }
    }
}

struct Workspace: View {
    @Environment(\.openSettings) private var openSettings
    @EnvironmentObject var reader: Reader
    var body: some View {
        NavigationSplitView(columnVisibility:$reader.columns) {
            LibrarySidebar().navigationSplitViewColumnWidth(min:215,ideal:264,max:370)
        } detail: {
            Group {
                if let paper = reader.paper {
                    ReadingDesk(paper:paper).navigationTitle(paper.title)
                } else {
                    LibraryWelcome().navigationTitle(appName)
                }
            }.modifier(ReadingDrop())
        }
        .overlay(alignment:.bottom) {
            ReadingFeedback().padding(.bottom,46)
        }
        .overlay { SideChat() }
        .disabled(reader.switching)
        .overlay {
            if reader.switching {
                ZStack {
                    Color.black.opacity(0.09).contentShape(Rectangle()).onTapGesture {reader.switching=false}
                    QuickSwitch().environmentObject(reader)
                        .background(Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:16))
                        .overlay {RoundedRectangle(cornerRadius:16).stroke(.primary.opacity(0.10))}
                        .shadow(color:.black.opacity(0.2),radius:24,y:10)
                }
            }
        }
        .onChange(of:reader.modelSettingsPage) {
            if reader.modelSettingsPage != nil { openSettings() }
        }
        .sheet(item:$reader.infoDraft) { draft in
            PaperInfoView(draft:draft).environmentObject(reader)
        }
        .toolbar {
            ToolbarItem(placement:.primaryAction) {
                ActionBar().environmentObject(reader)
            }
        }
        .onChange(of:reader.error, initial:true) { _, message in
            guard let message else { return }
            reader.error = nil
            DispatchQueue.main.async { AppDialog.notify(message) }
        }
    }
}

private struct LibraryWelcome: View {
    @EnvironmentObject private var reader: Reader
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let empty = reader.papers.isEmpty
        VStack(spacing:0) {
            Image(nsImage:NSApplication.shared.applicationIconImage)
                .resizable().scaledToFit().frame(width:96,height:96)
                .accessibilityHidden(true)
            Text("柚读").font(.system(size:26,weight:.semibold)).padding(.top,10)
            Text(empty ? "将 PDF 拖到这里，开始阅读" : "从侧边栏选择一篇论文，或将 PDF 拖到这里")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top,9)
            Button("导入 PDF…") { reader.choose() }
                .buttonStyle(.borderedProminent).controlSize(.large).padding(.top,24)
            if empty {
                Text("本地阅读和批注无需配置。翻译、解读和问答需连接模型服务。")
                    .font(.callout).foregroundStyle(.secondary).padding(.top,18)
                HStack(spacing:16) {
                    SettingsLink { Text("模型设置") }
                    Button("使用帮助") { HelpView.navigate(.start); openWindow(id:"help") }
                }.buttonStyle(.link).padding(.top,8)
            }
            HStack(spacing:22) {
                if empty {hint("⌘O","导入")} else {hint("⌘K","快速切换")}
                hint("⌘J","问答")
            }.padding(.top,24)
        }
        .padding(32)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color(nsColor:.windowBackgroundColor))
    }

    private func hint(_ keys: String, _ title: String) -> some View {
        HStack(spacing:6) {
            Text(keys).padding(.horizontal,5).padding(.vertical,2)
                .background(.quaternary,in:RoundedRectangle(cornerRadius:4))
            Text(title)
        }.font(.callout).foregroundStyle(.secondary)
    }
}

extension View {
    func readingSelection(_ selected:Bool)->some View {
        foregroundStyle(selected ? Color.accentColor : Color.primary)
            .padding(.horizontal,6).frame(height:26)
            .background(Color.accentColor.opacity(selected ? 0.10 : 0),in:RoundedRectangle(cornerRadius:6))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct TaskProgress: View {
    let job:Job
    @EnvironmentObject private var reader:Reader
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)) { time in
            Button {reader.showQueue=true} label: {
                HStack(spacing:5) {
                    if job.status=="排队中" { Image(systemName:"clock") }
                    else { ProgressView().controlSize(.mini) }
                    ViewThatFits(in:.horizontal) {
                        Text(job.compactStatus).fixedSize()
                        Text(job.kind.rawValue).fixedSize()
                    }.font(.callout).monospacedDigit()
                }
            }
            .help(job.detail(at:time.date)+"\n点击管理任务")
            .accessibilityLabel(job.detail(at:time.date))
        }
    }
}

private struct TranslationButton: View {
    @EnvironmentObject private var reader: Reader

    var body: some View {
        let job = reader.translationJob
        let title = job?.translationTitle ?? (reader.available ? "重新翻译" : "翻译")
        Button {
            if reader.translationJob != nil { reader.showQueue = true }
            else { reader.translate() }
        } label: {
            Label {
                Text(title).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
            } icon: {
                Image(systemName:"character.book.closed")
            }
        }
        .disabled(job == nil && !reader.canTranslate)
        .help(job.map { "翻译 · " + $0.status + "\n点击管理任务" }
              ?? (reader.sourceChinese ? "原文已是中文" : reader.available ? "重新翻译全文…" : "翻译全文"))
    }
}

struct ActionBar: View {
    @EnvironmentObject var reader: Reader
    @AppStorage("appearance") private var appearance = AppearanceMode.auto

    var body: some View {
        HStack(spacing:10) {
            if reader.paper != nil {
                TranslationButton().frame(width:88)
                Group {
                    if let job=reader.activeStudy(reader.current) {
                        TaskProgress(job:job)
                    } else {
                        Menu {
                            Button { reader.analyze(.quick) } label: {
                                Label(reader.briefNotes.isEmpty ? "生成速读":"重新生成速读…",systemImage:reader.briefNotes.isEmpty ? "bolt":"arrow.clockwise")
                            }
                            Button { reader.analyze(.deep) } label: {
                                Label(reader.deepNotes.isEmpty ? "生成精读":"重新生成精读…",systemImage:reader.deepNotes.isEmpty ? "text.book.closed":"arrow.clockwise")
                            }
                        } label: {Label("生成解读",systemImage:"sparkles")}
                        .menuStyle(.borderlessButton)
                    }
                }.frame(width:88)
                Divider().frame(height:17)
                DownloadBar()
                Divider().frame(height:17)
            }
            Button { reader.toggleChat() } label: {
                ChatIndicator(chat:reader.chat, visible:reader.asking)
            }.keyboardShortcut("j")
            Button { reader.showQueue.toggle() } label: {
                HStack(spacing:5) {
                    Image(systemName:reader.queue.failedCount > 0 ? "exclamationmark.circle":"list.bullet.rectangle")
                        .foregroundStyle(reader.queue.failedCount > 0 ? Color.orange : Color.primary)
                    Text("任务")
                    if reader.queue.count>0 {
                        Text(String(reader.queue.count)).monospacedDigit().font(.caption.bold())
                            .frame(minWidth:18,minHeight:18)
                            .background(.quaternary,in:Capsule())
                    }
                }.fixedSize()
            }.help("后台任务和诊断日志")
             .popover(isPresented:$reader.showQueue,arrowEdge:.bottom) { QueuePanel().environmentObject(reader) }
            Divider().frame(height:17)
            Menu {
                Picker("外观", selection:$appearance) {
                    ForEach(AppearanceMode.allCases,id:\.self) { mode in
                        Label(mode.label,systemImage:mode.icon).tag(mode)
                    }
                }.pickerStyle(.inline)
            } label: { Image(systemName:appearance.icon).frame(width:22,height:24) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("外观 · " + appearance.label).accessibilityLabel("外观").accessibilityValue(appearance.label)
            SettingsLink { Image(systemName:"gearshape").frame(width:22,height:24) }.help("设置").accessibilityLabel("设置")
        }.labelStyle(.titleAndIcon).buttonStyle(.borderless).controlSize(.regular)
         .tint(.primary).fixedSize().padding(.horizontal,16)
    }
}

struct ReadingDesk: View {
    @EnvironmentObject var reader: Reader
    @AppStorage("reading.notesFraction") private var savedFraction = 0.40
    let paper: Paper
    private var fraction: CGFloat { min(0.60, max(0.40, savedFraction)) }
    private func modeButton(_ mode:ReadingMode, _ symbol:String) -> some View {
        let selected = reader.mode == mode
        let key:KeyEquivalent = mode == .original ? "1":mode == .chinese ? "2":"3"
        return Button { reader.switchPDF(mode) } label: {
            Label(mode.rawValue,systemImage:symbol)
                .readingSelection(selected)
        }
        .keyboardShortcut(key,modifiers:.command)
        .help(mode.rawValue+" ⌘"+String(key.character))
    }

    var controls: some View {
        HStack(spacing:10) {
            HStack(spacing:2) {
                modeButton(.original,"doc.text")
                if reader.available {
                    modeButton(.chinese,"character.book.closed")
                    modeButton(.comparison,"rectangle.split.2x1")
                }
            }.frame(width:242,alignment:.leading).transaction { $0.disablesAnimations = true }
            Spacer(minLength:2)
            Button { reader.nudgeZoom(1/1.2) } label: { Image(systemName:"minus.magnifyingglass") }.keyboardShortcut("-")
            FitButton(reader:reader).fixedSize()
            Button { reader.nudgeZoom(1.2) } label: { Image(systemName:"plus.magnifyingglass") }.keyboardShortcut("=")
            Spacer(minLength:2)
            HStack(spacing:8) {
                if reader.dual {
                    Button { reader.toggleSync() } label: {
                        Image(systemName:"link")
                            .readingSelection(reader.synced)
                    }
                    .help(reader.synced ? "关闭同步滚动":"以当前操作侧恢复同步滚动")
                    .accessibilityLabel("同步滚动")
                } else if reader.complete {
                    Button { reader.showNotes(!reader.notesVisible) } label: {
                        Label("解读",systemImage:"sidebar.right")
                            .readingSelection(reader.notesVisible)
                    }.keyboardShortcut("i",modifiers:[.command,.option])
                     .help(reader.notesVisible ? "隐藏解读" : "显示解读")
                }
            }.frame(width:142,alignment:.trailing)
        }.buttonStyle(.borderless).padding(.horizontal).frame(height:44)
    }
    var body: some View {
        VStack(spacing:0) {
            controls
            Divider()
            GeometryReader { frame in
                let width = max(2,frame.size.width)
                let notesWidth = width * fraction
                let pdfWidth = reader.notesVisible ? width-notesWidth : width
                let paneWidth = reader.dual ? (pdfWidth-1)/2 : pdfWidth
                ZStack(alignment:.leading) {
                    VStack(spacing:0) {
                        ZStack(alignment:.leading) {
                            PDFPane(reader:reader)
                                .frame(width:paneWidth)
                                .opacity(reader.chinese ? 0 : 1)
                                .allowsHitTesting(!reader.chinese)
                                .accessibilityHidden(reader.chinese)
                            PDFPane(reader:reader,right:true)
                                .frame(width:paneWidth)
                                .frame(width:pdfWidth,alignment:.trailing)
                                .opacity(reader.mode == .original ? 0 : 1)
                                .allowsHitTesting(reader.mode != .original)
                                .accessibilityHidden(reader.mode == .original)
                            if reader.dual { Color(nsColor:.separatorColor).frame(width:1).offset(x:paneWidth).allowsHitTesting(false) }
                        }.frame(width:pdfWidth,alignment:.leading)
                         .transaction { $0.disablesAnimations = true }
                        Divider()
                        ReadingBar(paper:paper,find:reader.find)
                    }.frame(width:pdfWidth)
                    notesPanel.frame(width:notesWidth)
                        .offset(x:pdfWidth)
                        .opacity(reader.notesVisible ? 1 : 0)
                        .allowsHitTesting(reader.notesVisible)
                        .accessibilityHidden(!reader.notesVisible)
                    if reader.notesVisible {
                        splitHandle(total:width)
                            .offset(x:pdfWidth-6)
                    }
                }.frame(width:width,alignment:.leading)
                 .coordinateSpace(name:"readingColumns")
                 .clipped()
                .onAppear { reader.scheduleLayout() }
                .onChange(of:frame.size) { reader.scheduleLayout() }
                .onChange(of:paneWidth) { reader.scheduleLayout() }
            }
        }
    }
    private func splitHandle(total: CGFloat) -> some View {
        ZStack {
            Color(nsColor:.separatorColor).frame(width:1)
            Capsule().fill(.secondary).frame(width:4,height:32)
        }
        .frame(width:12)
        .contentShape(Rectangle())
        .background(ResizeCursor())
        .gesture(DragGesture(minimumDistance:1,coordinateSpace:.named("readingColumns"))
            .onChanged { drag in
                let next = min(0.60,max(0.40,1-drag.location.x/total))
                guard next != savedFraction else { return }
                savedFraction = next
                reader.scheduleLayout()
            })
        .onTapGesture(count:2) { savedFraction = 0.40 }
        .help("左右拖动调整解读宽度，双击恢复 40%")
        .accessibilityElement()
        .accessibilityLabel("解读栏宽度")
        .accessibilityValue("\(Int((fraction*100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            savedFraction = min(0.60,max(0.40,fraction + (direction == .increment ? 0.05 : -0.05)))
        }
    }

    @ViewBuilder var notesPanel: some View {
        if reader.complete {
            VStack(spacing:0) {
                if !reader.briefNotes.isEmpty && !reader.deepNotes.isEmpty {
                    Picker("解读模式",selection:Binding(get:{reader.quickSelected},set:{reader.selectArticle($0)})) {
                        Text("速读").tag(true)
                        Text("精读").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:164).padding(.vertical,8)
                    Divider()
                }
                NotesPane(reader:reader).frame(maxWidth:.infinity,maxHeight:.infinity)
            }.background(.background)
        }
    }
}

private struct ResizeCursor: NSViewRepresentable {
    final class Handle: NSView {
        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds,cursor:.resizeLeftRight)
        }
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
    }
    func makeNSView(context:Context) -> Handle { Handle() }
    func updateNSView(_ view:Handle,context:Context) {}
}
