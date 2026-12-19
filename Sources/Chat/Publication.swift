import Foundation

extension ChatEngine {
    static func publicationAnswer(_ question:String,statement:String)->String? {
        guard !question.contains("、"),!question.contains("和"),!question.contains("以及"),
              question.firstMatch(of:#/[0-9]{4}/#)==nil,
              let match=statement.firstMatch(of:#/\b([A-Z][A-Za-z0-9-]{2,})\s+((?:19|20)\d{2})\b/#),
              question.localizedCaseInsensitiveContains(String(match.1)) else {return nil}
        return "\(match.1) \(match.2) [1]"
    }
    /// Use only explicit publication statements from the first page, never bibliography years.
    static func publication(_ question:String,document:ChatDocument)->SourceLink? {
        guard question.range(of:#"哪年|哪一年|年份|何时发表|(?i:what year|publication year)"#,options:.regularExpression) != nil else {return nil}
        let text:String
        if let page=document.pages?.first {text=page.text}
        else if let index=ChatCatalog.shared.lookup(document.file) {
            text=index.chunks.prefix(4).filter{$0.page==0}.map(\.text).joined(separator:"\n")
        } else {return nil}
        var found=[String:String]()
        for line in text.prefix(4000).components(separatedBy:.newlines) {
            let s=line.trimmingCharacters(in:.whitespaces)
            guard s.count<180,s.range(of:#"(?i)^(published (as (a )?(conference )?paper )?(at|in)|accepted (at|by)|proceedings of)\s"#,options:.regularExpression) != nil else {continue}
            let years=s.matches(of:#/\b(?:19|20)[0-9]{2}\b/#)
            if years.count==1 {found[String(years[0].0)]=s}
        }
        guard found.count==1,let quote=found.values.first else {return nil}
        return SourceLink(document:document.id,title:document.title,page:0,excerpt:quote,kind:"出版信息")
    }

    static func duplicateClaim(_ a:String,_ b:String)->Bool {
        func clean(_ line:String)->String {
            line.replacingOccurrences(of:#"\[\d+\]"#,with:"",options:.regularExpression)
                .precomposedStringWithCompatibilityMapping.filter{!$0.isWhitespace && !$0.isPunctuation}
        }
        let x=clean(a),y=clean(b)
        if x==y {return true}
        guard min(x.count,y.count)>=20,
              ClaimCheck.numbers(ClaimCheck.normalized(a.replacingOccurrences(of:#"\[\d+\]"#,with:"",options:.regularExpression))) ==
              ClaimCheck.numbers(ClaimCheck.normalized(b.replacingOccurrences(of:#"\[\d+\]"#,with:"",options:.regularExpression))) else {return false}
        for token in ["不","未","无","非","否","仅","低于","高于","提升","下降","没有","not ","without ","increase","decrease"] {
            if a.localizedCaseInsensitiveContains(token) != b.localizedCaseInsensitiveContains(token) {return false}
        }
        func grams(_ s:String)->Set<String> {Set(zip(s,s.dropFirst()).map{String($0.0)+String($0.1)})}
        let left=grams(x),right=grams(y)
        return left.intersection(right).count*100 >= 83*max(left.count,right.count)
    }
}
