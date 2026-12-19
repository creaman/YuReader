import Foundation

struct ReaderError: Error { let value:String; init(_ text:String){value=text} }
struct Client { let base:URL; let key:String; let model:String }
enum Library {
    static func load<T:Decodable>(_ file:URL,fallback:T) -> T { fallback }
    static func save<T:Encodable>(_ value:T,to:URL) throws {}
}
@main struct EvidenceTests {
    static func main() throws {
        let plan = Outline(title:"A",overview:"B",topics:[.init(question:"X",pages:[7,2]),.init(question:"Y",pages:[1,7])])
        precondition(plan.valid(7) && !plan.valid(4))
        precondition(ReadingPolicy.damaged("�����abc"))
        precondition(!ReadingPolicy.recommend(pages:10,weak:1,complex:0))
        precondition(ReadingPolicy.recommend(pages:10,weak:4,complex:0))
        precondition(ReadingPolicy.recommend(pages:10,weak:0,complex:4))
        precondition(ReadingPolicy.match("multi-modal 中文证据",lines:["abc","Multi-","modal 中文证据"]) == 1...2)
        precondition(ReadingPolicy.match("efficient flows",lines:["eﬃcient","ﬂows"]) == 0...1)
        let fragment="this sentence describes a unique constraint"
        let scanQuote="position estimates of the brightest individual stars"
        let scanRows=["position estimates of","the br1ghtest individual stars"]
        precondition(ReadingPolicy.scanMatch(scanQuote,lines:scanRows) == 0...1)
        precondition(ReadingPolicy.scanMatch(scanQuote,lines:scanRows+scanRows) == nil)
        precondition(ReadingPolicy.scanMatch(scanQuote,lines:scanRows.reversed()) == nil)
        precondition(ReadingPolicy.scanMatch(scanQuote,lines:[scanRows[0],String(repeating:"noise",count:10),scanRows[1]]) == nil)
        precondition(ReadingPolicy.match(fragment+" trailing",lines:["before",fragment]) == 1...1)
        precondition(ReadingPolicy.match(fragment+" trailing",lines:[fragment,fragment]) == nil)
        precondition(ReadingPolicy.match("repeated",lines:["repeat"]) == nil)
        precondition(ReadingPolicy.match("missing",lines:["abc"]) == nil)
        let chunks = Evidence.split([ParsedPage(text:String(repeating:"文",count:1210)),ParsedPage(text:"证据")])
        precondition(chunks.count==3 && chunks[1].text.count==130)
        let missing = Evidence.missingValues(in:[["指标","A","B"],["X","1,740","2.35"],["Y","6.00","100%"]],evidence:"1740 6.00 100 %")
        precondition(missing == ["2.35"])
        let unit = try Evidence.normalized([3,4])
        precondition(unit == [0.6,0.8])
        do { _ = try Evidence.normalized([0,0]); fatalError() } catch {}
        print("PASS nonlinear outline, OCR, quote matching, chunk overlap, numeric evidence and vector normalization")
    }
}
