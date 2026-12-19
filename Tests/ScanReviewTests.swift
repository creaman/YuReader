import Foundation

@main struct ScanReviewTests {
    static func main() async throws {
        var attempts = [Int]()
        var retries = 0
        let recovered = try await ScanMath.review({ attempt in
            attempts.append(attempt)
            if attempt == 0 { throw URLError(.timedOut) }
            return "10⁶"
        },retry:{ retries += 1 })
        precondition(recovered == "10⁶" && attempts == [0,1] && retries == 1)
        print("PASS timeout followed by successful retry")
        for (error,limit) in [(URLError.Code.timedOut,2),(.cancelled,1),(.notConnectedToInternet,1)] {
            attempts = []
            do {
                _ = try await ScanMath.review({ n in
                    attempts.append(n)
                    throw URLError(error)
                },retry:{})
                fatalError("Expected error")
            } catch let failure as URLError {
                precondition(failure.code == error && attempts.count == limit)
            }
        }
        precondition(!ScanMath.retryable(ModelHTTPError(status:401,message:"")))
        precondition(ScanMath.retryable(ModelHTTPError(status:503,message:"")))
        print("PASS retry ceiling, cancellation, offline, authorization and transient HTTP errors")
        let a=ScanMath.Band(box:[],text:"在对照实验中，研究者发现")
        let b=ScanMath.Band(box:[],text:"结果与此前的预测一致，并且在多次试验中可以重复。")
        let (x,y)=ScanMath.atPause(a,b)
        precondition(x.text.hasSuffix("，") && x.text+y.text==a.text+b.text)
        var number=a
        number.text="结果显示，10⁶"
        precondition(ScanMath.atPause(number,b).0.text==number.text)
        if let path=ProcessInfo.processInfo.environment["SCAN_REPLAY"] {
            let data=try Data(contentsOf:URL(fileURLWithPath:path))
            let pages=try JSONDecoder().decode([[ScanMath.Band]].self,from:data)
            for i in pages.indices.dropFirst() {
                guard let l=pages[i-1].last,let r=pages[i].first else {continue}
                let (u,v)=ScanMath.atPause(l,r)
                precondition(u.text+v.text==l.text+r.text)
                print("SEAM",i,u.text.suffix(28),"|",v.text.prefix(35))
            }
        }
        print("PASS shared punctuation boundary and unchanged text")
        let split = ScanMath.bridge("a classi-", "fication problem")
        precondition(split?.0.contains("classification") == true && split?.1.contains("classification") == true)
        precondition(ScanMath.bridge("in a very","large sample") != nil)
        precondition(ScanMath.bridge("End.","continued") == nil && ScanMath.bridge("continued","Methods") == nil)
        print("PASS hyphenation, continued sentences and section boundaries")
    }
}
