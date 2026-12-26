import Foundation

struct ReadingCue: Codable, Equatable {
    let label: String
    let detail: String
    let page: Int
    let quote: String
}

struct ReadingDiagram: Codable, Equatable {
    let kind: String
    let items: [ReadingCue]
}

struct ReadingDemo: Codable, Equatable {
    struct Item: Codable, Equatable {
        let label,without,reason:String
    }
    let prompt,full:String
    let items:[Item]
    var valid:Bool {
        (2...4).contains(items.count) && !prompt.isEmpty && !full.isEmpty &&
        Set(items.map(\.label)).count==items.count &&
        items.contains { $0.without != full } &&
        items.allSatisfy { !$0.label.isEmpty && !$0.without.isEmpty && !$0.reason.isEmpty }
    }
}

struct Passage: Codable, Equatable {
    var demo:ReadingDemo?
    var explanation: String
    var diagram: ReadingDiagram?
    var lessonRefs:[Int]?
    var cueRefs: [Int]?
    var highlights: [ReadingCue]?
    var highlightRefs: [Int]?
    var phrases: [String:Int]?
    var caption: String?
    var table: [[String]]?
    var illustrations:[Illustration]?
    struct FactRow:Codable,Equatable { let fact:PaperFact; let ref:Int }
    var factRows:[FactRow]?
    var anchors: [Citation]?
    var chart: String?
    var sourceEquation:Int?
    var baseline:String?
    var comparisonKey:String?
    var originals: [Illustration]?
    var cells: [String:Int]?
    var cautions: [String]?
    var unchecked: [String]?
}

struct Note: Codable, Identifiable, Equatable {
    let id: Int
    var passages: [Passage]
    let model: String
    var overview: String?
    var title: String?
    var topicCount: Int
    var chapter: String
    var isQuick: Bool
    var topics:[ReadingPointer]?
}

extension Note {
    /// Apply the same structural checks before opening or restoring a published edition.
    static func read(_ file:URL, pages:Int, quick:Bool) throws -> [Note] {
        let notes = try JSONDecoder().decode([Note].self, from:Data(contentsOf:file))
        let invalid = ReaderError("解读文件的章节、引用或图表位置无效。")
        guard pages > 0, !notes.isEmpty else { throw invalid }
        for (index,note) in notes.enumerated() {
            guard note.id == index, note.isQuick == quick, note.topicCount == notes.count,
                  !note.passages.isEmpty else { throw invalid }
            for passage in note.passages {
                for ref in passage.anchors ?? [] {
                    guard (0..<pages).contains(ref.page), ref.rect == nil || ref.rect?.count == 4 else { throw invalid }
                }
                for image in (passage.illustrations ?? []) + (passage.originals ?? []) {
                    guard (0..<pages).contains(image.page), Illustration.validID(image.id),
                          NoteParser.box(image.box) != nil else { throw invalid }
                }
            }
        }
        return notes
    }
}
