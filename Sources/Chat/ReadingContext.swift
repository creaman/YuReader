import Foundation

struct ReadingContext: Codable, Equatable {
    let document: String
    let chapter: String
    let topics: [ReadingPointer]

    init(document: String, note: Note) {
        self.document = document
        chapter = note.chapter
        topics = note.topics ?? []
    }

    // Topic IDs belong to one guide. Never guess a destination from chapter numbers.
    static func destinations(_ note: Note, in other: [Note]) -> [Int] {
        let ids = Set((note.topics ?? []).map(\.id))
        guard !ids.isEmpty, other.first?.topicCount == other.count else { return [] }
        return other.indices.filter { i in
            other[i].isQuick != note.isQuick && other[i].topics?.contains { ids.contains($0.id) } == true
        }
    }

    func applies(to thread: Conversation) -> Bool {
        [.current, .strict].contains(thread.range) && thread.ids == [document]
    }

    // A suggested question may belong to a different chapter than the last answer.
    static func resolve(_ question:String, thread:Conversation, notes:[Note], active:ReadingContext?) -> ReadingContext? {
        guard let document=thread.ids.first, thread.ids.count==1,
              thread.range == .current || thread.range == .strict else {return nil}
        if let note=notes.first(where:{ note in
            note.topics?.contains { $0.followUp == question || $0.question == question } == true
        }) {
            return ReadingContext(document:document,note:note)
        }
        return active?.document==document ? active:nil
    }

    // This is a search hint only. Citations always come from the evidence retriever.
    var hint: String {
        String(([chapter] + topics.map(\.question)).joined(separator:" ").prefix(240))
    }

    static func suggestions(thread: Conversation, context: ReadingContext?,
                            notes: [Note], limit: Int = 3) -> [String] {
        let last = thread.turns.last
        var seen = Set(thread.turns.map { $0.question.trimmingCharacters(in:.whitespacesAndNewlines) })
        var results = [String]()
        func add(_ question: String) {
            let clean = question.trimmingCharacters(in:.whitespacesAndNewlines)
            guard results.count < limit, !clean.isEmpty, seen.insert(clean).inserted else { return }
            results.append(clean)
        }
        switch thread.range {
        case .library:
            (last == nil ? ["有哪些论文研究相同的问题？","总结库中的主要研究方向和证据。"] :
                ["哪些论文给出了不同的结论？","这些研究的实验条件有哪些差异？"]).forEach(add)
        case .compare:
            (last == nil ? ["这些论文的研究目标和方法有何区别？","哪些结果可以直接比较？"] :
                ["这些差异能否由实验设置解释？","各篇论文分别有哪些局限？"]).forEach(add)
        case .current, .strict:
            let active = context.flatMap { $0.applies(to:thread) ? $0:nil }
            let topics = notes.flatMap { $0.topics ?? [] }
            if let active {
                for topic in active.topics { add(topic.followUp) }
                if last == nil { active.topics.forEach { add($0.question) } }
            }
            if let last, let doc = thread.ids.first {
                var pages=Set<Int>()
                for source in last.sources.values where source.document==doc && source.web==nil {
                    pages.insert(source.page+1)
                }
                let body=last.question+" "+String(last.answer.prefix(1200))
                let terms=Set(KnowledgeIndex.terms(body))
                var ranked=[(index:Int,score:Int)]()
                for (i,topic) in topics.enumerated() {
                    let words=KnowledgeIndex.terms(topic.question+" "+topic.followUp)
                    let overlap=terms.intersection(words).count
                    let score=overlap+4*pages.intersection(topic.pages).count
                    if score>0 {ranked.append((i,score))}
                }
                ranked.sort { left,right in
                    if left.score == right.score {return left.index < right.index}
                    return left.score > right.score
                }
                if last.sources.isEmpty {
                    add("请先列出与上个问题直接相关的原文和页码。")
                }
                for item in ranked where item.score>=3 {add(topics[item.index].followUp)}
                add("上面的结论有哪些原文证据？")
                add("这个结论在哪些条件下可能不成立？")
            } else if let first=topics.first,let end=topics.last {
                add(first.question)
                add(topics[topics.count/2].question)
                add(end.question)
            }
            if last == nil {
                ["论文解决了什么问题？","核心方法和已有工作有何区别？","实验是否充分支持结论？"].forEach(add)
            }
        }
        return results
    }
}
