import PDFKit
import WebKit
import UniformTypeIdentifiers

extension ArticleHTML {
    static func markup(_ notes:[Note],paper:Paper,document:PDFDocument?,translated:Bool)->String {
        render(notes,title:paper.title,pages:paper.pages,translated:translated,firstPage:document?.page(at:0)?.string ?? "") { index,box in
            guard box.count==4,box[2]>box[0],let page=document?.page(at:index) else {return nil}
            guard let image=Analysis.jpegWithSize(page,width:min(3400,max(1700,1100/(box[2]-box[0]))),box:box) else {return nil}
            return IllustrationImage(base64:image.data.base64EncodedString(),width:image.width,height:image.height)
        }
    }
}

// A private renderer keeps the export independent of the visible pane and its scroll position.
@MainActor final class ArticleExport:NSObject, WKNavigationDelegate {
    private var pending:CheckedContinuation<Void,Error>?
    private func finish(_ error:Error? = nil) {
        guard let continuation=pending else {return}
        pending=nil
        if let error {continuation.resume(throwing:error)}
        else {continuation.resume()}
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {finish()}
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {finish(error)}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {finish(error)}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {finish(ReaderError("导出进程已退出，请重试。"))}

    func html(paper:Paper,notes:[Note],source:URL,template:URL) async throws ->String {
        let (markup,previews)=try await Task.detached(priority:.userInitiated) {
            guard let doc=PDFDocument(url:source),doc.pageCount==paper.pages else {throw ReaderError("原文不可读。")}
            let markup=ArticleHTML.markup(notes,paper:paper,document:doc,translated:false)
            let cited=Set(notes.flatMap(\.passages).flatMap { ($0.anchors ?? []).map(\.page) })
            var previews=[String:String]()
            for index in cited.sorted().prefix(60) {
                autoreleasepool {
                    if let page=doc.page(at:index),let data=Analysis.jpeg(page,width:1250) {
                        previews[String(index)]=data.base64EncodedString()
                    }
                }
            }
            return (markup,previews)
        }.value
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web=WKWebView(frame:CGRect(x:0,y:0,width:760,height:900),configuration:config)
        web.navigationDelegate=self
        let timeout=Task { [weak self] in
            try await Task.sleep(for:.seconds(30))
            self?.finish(ReaderError("加载导出模板超时。"))
        }
        defer {timeout.cancel();web.navigationDelegate=nil;web.stopLoading()}
        try await withCheckedThrowingContinuation { continuation in
            pending=continuation
            if web.loadFileURL(template,allowingReadAccessTo:template)==nil {finish(ReaderError("无法加载解读模板。"))}
        }
        return try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript("render(html,id,0); return standalone(id,previews)",
                arguments:["html":markup,"id":paper.id,"previews":previews],in:nil,in:.page) { result in
                switch result {
                case .success(let value):
                    guard let html=value as? String,!html.isEmpty else {
                        continuation.resume(throwing:ReaderError("无法导出解读。"))
                        return
                    }
                    continuation.resume(returning:html)
                case .failure(let error): continuation.resume(throwing:error)
                }
            }
        }
    }
}

// Capture the requested edition before the save panel enters its modal run loop.
struct DownloadRequest {
    let paper:Paper
    let format:DownloadFormat
    let writing: WritingExport?
    let notes:[Note]

    @MainActor init?(_ format:DownloadFormat,reader:Reader) {
        guard let paper=reader.paper else {return nil}
        self.paper=paper
        self.format=format
        switch format {
        case .quick,.quickMD: notes=reader.briefNotes
        case .deep,.deepMD: notes=reader.deepNotes
        default: notes=[]
        }
        switch format {
        case .quickMD,.deepMD:
            writing = WritingExport(content:.article(paper,notes),title:paper.title,suffix:format.filenameSuffix)
        case .annotations:
            guard reader.marks.hasMarks(paper.id) else {return nil}
            writing = WritingExport(content:.annotations(reader.marks.entries(for:paper.id),[paper]),title:paper.title,suffix:format.filenameSuffix)
        case .bibtex:
            writing = WritingExport(content:.references([paper]),title:paper.title)
        default: writing = nil
        }
        if (format.html || format == .quickMD || format == .deepMD) && (notes.isEmpty || notes.count != notes.first?.topicCount) {return nil}
        if format == .chinese && !reader.available {return nil}
        guard FileManager.default.fileExists(atPath:source.path) else {return nil}
    }

    var source:URL {format == .chinese ? paper.translation:paper.original}

    func write(to destination:URL,template:URL?) async throws {
        if let writing {
            try writing.render().write(to:destination,atomically:true,encoding:.utf8)
        } else if format.html {
            guard let template else {throw ReaderError("找不到解读模板。")}
            let html=try await ArticleExport().html(paper:paper,notes:notes,source:source,template:template)
            try html.write(to:destination,atomically:true,encoding:.utf8)
        } else {
            try Data(contentsOf:source,options:.mappedIfSafe).write(to:destination,options:.atomic)
        }
    }
}

extension Reader {
    func download(_ format:DownloadFormat) {
        if format == .annotations && !flushAnnotations() {return}
        guard let request=DownloadRequest(format,reader:self) else {return}
        if let writing = request.writing { previewExport(writing); return }
        let panel=NSSavePanel()
        panel.allowedContentTypes=format.html ? [.html]:[.pdf]
        panel.nameFieldStringValue=format.filename(request.paper.title)
        guard panel.runModal() == .OK,let destination=panel.url else {return}
        Task {
            do {
                try await request.write(to:destination,template:Bundle.main.url(forResource:"reader",withExtension:"html"))
                showSavedFile(destination)
            } catch {self.error=error.localizedDescription}
        }
    }
}
