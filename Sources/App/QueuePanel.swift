import SwiftUI

struct JobStatus: View {
    let job: Job
    var detailed=false
    var body: some View {
        HStack(spacing:4) {
            Image(systemName:job.failure != nil ? "exclamationmark.triangle" : job.status == "排队中" ? "clock" : "circle.dotted")
            Text(detailed ? job.kind.rawValue+" · "+(job.failure == nil ? job.status : "失败") : job.compactStatus)
                .monospacedDigit().lineLimit(detailed ? nil:1).truncationMode(.tail)
        }.font(.caption)
         .foregroundStyle(job.failure == nil ? Color.secondary : Color.orange)
         .help(job.failure ?? job.status)
    }
}

struct QueuePanel: View {
    @EnvironmentObject var reader: Reader
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("后台任务").font(.headline)
                Spacer()
                if !reader.queue.jobs.isEmpty {
                    Text("运行 \(reader.queue.runningCount)/\(reader.queue.limit)  ·  等待 \(reader.queue.count - reader.queue.runningCount)  ·  失败 \(reader.queue.failedCount)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            if reader.queue.jobs.isEmpty {
                Text("暂无任务").frame(maxWidth:.infinity).padding().foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing:12) {
                        ForEach(reader.queue.jobs) { job in
                            if let paper = reader.papers.first(where:{$0.id == job.paperID}) {
                                HStack {
                                    VStack(alignment:.leading,spacing:5) {
                                        Button {
                                            reader.showQueue = false
                                            if reader.current != paper.id { reader.select(paper.id) }
                                        } label: { Text(paper.title).lineLimit(2).multilineTextAlignment(.leading) }
                                        .buttonStyle(.plain).help("打开论文")
                                        JobStatus(job:job,detailed:true)
                                        if job.active, let start=job.started {
                                            TimelineView(.periodic(from:start,by:1)) { context in
                                                let seconds=max(0,Int(context.date.timeIntervalSince(start)))
                                                Text("已用时 " + String(format:"%d:%02d",seconds/60,seconds%60) + job.quietTime(at:context.date))
                                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                            }
                                        }
                                        if let reason = job.failure {
                                            Text(reason).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                        }
                                    }
                                    Spacer()
                                    if job.failure != nil {
                                        Button("重试") { reader.retry(job) }.help("从已保存的进度继续")
                                    }
                                    Button(job.failure != nil ? "移除" : reader.queue.isWaiting(job.id) ? "取消" : "停止") {
                                        reader.queue.cancel(job.id)
                                    }.disabled(job.status == "停止中")
                                }
                                Divider()
                            }
                        }
                    }
                }.frame(height:min(350,CGFloat(reader.queue.jobs.count)*98+CGFloat(reader.queue.failedCount)*44))
            }
            Divider()
            HStack {
                Button {
                    if !FileManager.default.fileExists(atPath:Journal.file.path) {
                        try? FileManager.default.createDirectory(at:Library.logs,withIntermediateDirectories:true)
                        FileManager.default.createFile(atPath:Journal.file.path,contents:nil)
                    }
                    NSWorkspace.shared.open(Journal.file)
                } label: { Label("查看日志",systemImage:"doc.text.magnifyingglass") }
                Spacer()
                if reader.queue.count>0 {Text("退出后保留未完成任务").font(.caption).foregroundStyle(.secondary)}
            }
        }.padding(16).frame(width:400)
    }
}
