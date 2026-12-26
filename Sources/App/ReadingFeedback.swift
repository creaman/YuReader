import SwiftUI

struct ReaderNotice {
    enum Action {
        case paper(String), article(String,Bool), translation(String), tasks, back, reveal(URL)
        var label:String {
            switch self {
            case .paper: return "打开"
            case .article,.translation: return "查看"
            case .tasks: return "任务"
            case .back: return "返回"
            case .reveal: return "在访达中显示"
            }
        }
    }
    let message:String
    let action:Action?
    let details:String
}

struct ReadingFeedback:View {
    @EnvironmentObject private var reader:Reader
    var body:some View {
        if reader.importProgress != nil || reader.notice != nil {
            HStack(spacing:9) {
                if let progress=reader.importProgress {
                    ProgressView().controlSize(.small)
                    Text(progress).monospacedDigit()
                } else if let notice=reader.notice {
                    Image(systemName:notice.details.isEmpty ? "checkmark.circle":"exclamationmark.circle")
                        .foregroundStyle(notice.details.isEmpty ? Color.secondary:Color.orange)
                    Text(notice.message).lineLimit(1).truncationMode(.middle)
                        .help(notice.details.isEmpty ? notice.message:notice.details)
                    if let action=notice.action {
                        Button(action.label) {reader.activateNotice(action)}.fixedSize()
                            .foregroundStyle(Color.accentColor)
                    }
                    if !notice.details.isEmpty {
                        Button("详情") {reader.error=notice.details;reader.notice=nil}
                    }
                    Button {reader.notice=nil} label:{Image(systemName:"xmark").font(.caption)}
                        .foregroundStyle(.secondary).accessibilityLabel("关闭提示")
                }
            }.buttonStyle(.plain).font(.callout)
                .padding(.horizontal,14).padding(.vertical,8)
                .background(.regularMaterial,in:Capsule()).shadow(color:.black.opacity(0.1),radius:5)
                .padding(.horizontal,24)
        }
    }
}
