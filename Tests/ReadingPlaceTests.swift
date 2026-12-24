import Foundation

@main struct ReadingPlaceTests {
    static func main() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        precondition(ReadingPlace.load("a",defaults:defaults).page == 0)
        let a = ReadingPlace(id:"a",page:12,fraction:0.42,zoom:1.44,mode:.comparison,expanded:false,quick:false,
                             synced:false,other:PDFPosition(page:8,fraction:0.6),section:3,sectionFraction:0.71,
                             briefPosition:ArticleBookmark(section:2,fraction:0.3,folds:[0,4],block:1,offset:0.21),
                             deepPosition:ArticleBookmark(section:3,fraction:0.71,folds:[],block:2,offset:0.51),
                             zoomByMode:["原文":1.2,"中文":1.5])
        var invalid=a
        invalid.section = -1
        invalid.sectionFraction=1.4
        invalid.other=PDFPosition(page:100,fraction:-1)
        let fixed=invalid.valid(pages:20,translated:true)
        precondition(fixed.section==0 && fixed.sectionFraction==1)
        precondition(fixed.other==PDFPosition(page:19,fraction:0))
        precondition(a.valid(pages:20,translated:false).other==nil)
        print("PASS separate comparison and chapter positions, bounds and missing translation")
        let b = ReadingPlace(id:"b",page:3,mode:.chinese)
        a.save(defaults)
        b.save(defaults)
        precondition(defaults.string(forKey:"reading.last") == "b")
        precondition(ReadingPlace.load("a",defaults:defaults) == a)
        precondition(ReadingPlace.load("b",defaults:defaults) == b)
        precondition(a.valid(pages:20,translated:true) == a)
        let fallback = a.valid(pages:4,translated:false)
        precondition(fallback.page == 3 && fallback.mode == .original)
        let broken = ReadingPlace(id:"x",page:-5,fraction:4,zoom:15).valid(pages:1,translated:false)
        precondition(broken.page == 0 && broken.fraction == 1 && broken.zoom == 5)
        print("PASS initial reading place, per-paper restoration, last document and fallback")

        var history = ReadingHistory()
        history.record(a)
        history.record(a)
        precondition(history.past.count == 1)
        precondition(history.step(forward:false,from:b) == a)
        precondition(history.step(forward:true,from:a) == b)
        precondition(history.step(forward:false,from:b) == a)
        history.record(a)
        precondition(history.future.isEmpty)
        for i in 0..<120 { history.record(ReadingPlace(id:"b",page:i)) }
        precondition(history.past.count == 100)
        history.remove("b")
        precondition(history.past.isEmpty)
        print("PASS back/forward, branching, bounded history and deletion")

        let text = "📚 译文 café\nCafe research RESEARCH"
        let hits = PDFTextMatch.scan(text,page:12,query:"  cafe ")
        precondition(hits.count == 2 && hits[0].page == 12)
        precondition((text as NSString).substring(with:hits[0].range) == "café")
        precondition(PDFTextMatch.scan(text,page:1,query:"译文").count == 1)
        precondition(PDFTextMatch.scan(text,page:1,query:"research").count == 2)
        precondition(PDFTextMatch.scan(text,page:1,query:" ").isEmpty)
        precondition(PDFTextMatch.scan("",page:2,query:"x").isEmpty)
        print("PASS PDF text matching, UTF-16 offsets, Chinese, repeated matches and empty queries")
    }
}
