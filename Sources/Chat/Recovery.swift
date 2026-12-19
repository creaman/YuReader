import Foundation

extension ChatEngine {
    /// Retry inside the original allowlist. Never forward a model rewrite to a web provider.
    func recover(_ question:String,docs:[ChatDocument],history:String,prior:[SourceLink], keywords:String?=nil) async throws -> [SourceLink] {
        await update("补查缺失的原文依据","")
        let prompt="""
        将问题改写为英文论文中可能出现的 3 至 7 个检索关键词（保留数学符号，去掉论文标题）。只输出空格分隔的关键词，不要回答，不要猜数值。前文 \(history.suffix(400))
        当前问题 \(question)
        """
        let words:String
        if let keywords {words=keywords}
        else {words=try await TokenMeter.measure("recover") { try await client.send(prompt,limit:110) }}
        ChatTrace.record("recover",words)
        try Task.checkCancellation()
        let vector=try? await TokenMeter.measure("recoverVector") { try await embedder?.embed([words]).first }
        let search=ChatRetrieval(query:words,vector:vector,profile:embedder?.vectorProfile,comparing:false)
        let next=try await TokenMeter.measure("recoverSearch") { try search.candidates(docs) }
        return Array(next.filter { item in
            !prior.contains { $0.document==item.document && $0.page==item.page && $0.excerpt.contains(item.excerpt) }
        }.prefix(3))
    }
}
