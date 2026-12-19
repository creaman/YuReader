import Foundation

/// Only highlight a translation when distinctive shared identifiers select one unique region.
enum ParallelAnchor {
    static func keys(_ s:String)->Set<String> {
        let text=ClaimCheck.normalized(s)
        let words=text.matches(of:#/[A-Za-z][A-Za-z0-9-]{2,}/#).map{String($0.0)}
        let names=words.filter{$0.dropFirst().contains(where:{$0.isUppercase || $0.isNumber})}
        let numbers=ClaimCheck.numbers(text).filter{$0.count>=2}
        return Set(names.map{$0.lowercased()}).union(numbers)
    }
    static func locate(_ original:String,lines:[String])->ClosedRange<Int>? {
        let query=keys(original)
        guard !query.isEmpty else {return nil}
        let shared=lines.map{keys($0).intersection(query)}
        var best=0,regions=[ClosedRange<Int>]()
        for start in shared.indices where !shared[start].isEmpty {
            var seen=Set<String>()
            for end in start..<min(start+3,lines.count) where !shared[end].isEmpty {
                let old=seen.count
                seen.formUnion(shared[end])
                guard seen.count>old else {continue}
                let score=seen.count*10-(end-start)
                if score>best {best=score;regions=[]}
                if score==best {regions.append(start...end)}
            }
        }
        guard regions.count==1,let match=regions.first else {return nil}
        if best<18 && !shared[match.lowerBound].contains(where:{$0.count>=5 && $0.contains(where:\.isLetter)}) {return nil}
        return match
    }
}

struct ParagraphMap:Codable {
    struct Pair:Codable {
        let original,translated:String
        let source,target:[Double]
    }
    let digest:String
    let pages:[[Pair]]
    var scan:[ScanPage]? = nil

    struct ScanPage:Codable {
        let lines,blocks:[OCRLine]

        func locate(_ query:String,page:Int,reverse:Bool)->Citation? {
            guard query.count>=18 else {return nil}
            let source=reverse ? blocks:lines
            let target=reverse ? lines:blocks
            func valid(_ item:OCRLine)->Bool {
                let r=item.rect
                return r.count==4 && r.allSatisfy(\.isFinite) && r[2]>0 && r[3]>0
            }
            var text="",offsets=[Int]()
            for (index,line) in source.enumerated() where valid(line) {
                let s=FactSheet.key(line.text).lowercased().filter{$0.isLetter || $0.isNumber}
                text+=s
                offsets+=Array(repeating:index,count:s.count)
            }
            guard let match=text.range(of:query),
                  text[match.upperBound...].range(of:query)==nil else {return nil}
            let start=text.distance(from:text.startIndex,to:match.lowerBound)
            guard offsets.indices.contains(start+query.count-1) else {return nil}
            let region=source[offsets[start]...offsets[start+query.count-1]].filter(valid)
            func bounds(_ items:[OCRLine])->[Double] {
                var x=1.0,y=1.0,r=0.0,b=0.0
                for item in items {
                    let v=item.rect
                    x=min(x,v[0]); y=min(y,v[1]); r=max(r,v[0]+v[2]); b=max(b,v[1]+v[3])
                }
                return [max(0,x),max(0,y),min(1,r),min(1,b)]
            }
            let box=bounds(region)
            guard box[3]-box[1]<0.48 else {return nil}
            let hits=target.filter { item in
                guard valid(item) else {return false}
                let r=item.rect
                let overlap=min(box[2],r[0]+r[2])-max(box[0],r[0])
                let vertical=min(box[3]+0.012,r[1]+r[3])-max(box[1]-0.012,r[1])
                return overlap>0.45*min(r[2],box[2]-box[0]) && vertical>0.001
            }
            guard !hits.isEmpty else {return nil}
            let rect=bounds(hits)
            let quote=hits.map(\.text).joined(separator:" ")
            guard rect[3]-rect[1]<0.52,rect[3]>rect[1],rect[2]>rect[0],quote.count>=8 else {return nil}
            return Citation(page:page,quote:quote,rect:[rect[0],rect[1],rect[2]-rect[0],rect[3]-rect[1]],start:-3,end:-3)
        }
    }

    func resolve(_ text:String,page:Int,reverse:Bool=false)->Citation? {
        guard pages.indices.contains(page) else {return nil}
        func key(_ s:String)->String {FactSheet.key(s).lowercased().filter{$0.isLetter || $0.isNumber}}
        let q=key(text)
        guard q.count>=8 else {return nil}
        if let scan, scan.indices.contains(page), !scan[page].lines.isEmpty,
           let hit=scan[page].locate(q,page:page,reverse:reverse) {return hit}
        var candidates=[(Int,Pair)]()
        for pair in pages[page] {
            let target=key(reverse ? pair.translated:pair.original)
            guard target.count>=8 else {continue}
            if target.contains(q) {candidates.append((q.count,pair));continue}
            if q.contains(target),target.count>=16 {candidates.append((target.count,pair));continue}
            let width=min(14,q.count)
            var score=0
            var rest=q[...]
            while !rest.isEmpty {
                let fragment=rest.prefix(width)
                if fragment.count==width && target.contains(fragment) {score+=width}
                rest=rest.dropFirst(width)
            }
            if score>=max(28,q.count/3) {candidates.append((score,pair))}
        }
        // A sentence may straddle two vertically adjacent blocks in the same column.
        if q.count>=24,!candidates.contains(where:{$0.0==q.count}) {
            let blocks=pages[page]
            for (a,b) in zip(blocks,blocks.dropFirst()) {
                let left=key(reverse ? a.translated:a.original)
                let right=key(reverse ? b.translated:b.original)
                let joined=left+right
                let score:Int
                if let span=joined.range(of:q) {
                    let prefix=joined[..<span.lowerBound].count
                    guard left.count-prefix>=10,q.count-(left.count-prefix)>=10 else {continue}
                    score=q.count
                } else {
                    // Require ordered, unique context on both sides of an OCR or equation break.
                    guard q.count>=40,left.count>=16,right.count>=16 else {continue}
                    let head=String(q.prefix(16)),tail=String(q.suffix(16))
                    guard let a=left.range(of:head,options:.backwards),let b=right.range(of:tail),
                          !right.contains(head),!left.contains(tail) else {continue}
                    let length=left[a.lowerBound...].count+right[..<b.upperBound].count
                    guard abs(length-q.count)<=max(8,q.count/5) else {continue}
                    score=q.count-1
                }
                func union(_ x:[Double],_ y:[Double])->[Double]? {
                    guard x.count==4,y.count==4,abs(x[0]-y[0])<0.08,
                          y[1]>=x[1],y[1]-x[3]<0.05,y[3]-x[1]<0.55 else {return nil}
                    return [min(x[0],y[0]),x[1],max(x[2],y[2]),max(x[3],y[3])]
                }
                guard let source=union(a.source,b.source),let target=union(a.target,b.target) else {continue}
                candidates.append((score,Pair(original:a.original+" "+b.original,translated:a.translated+" "+b.translated,source:source,target:target)))
            }
        }
        if q.count>=36 && candidates.isEmpty {
            // Independent fragments tolerate OCR substitutions without matching by page alone.
            let fragments=stride(from:0,through:q.count-12,by:6).map{String(q.dropFirst($0).prefix(12))}
            for pair in pages[page] {
                let target=key(reverse ? pair.translated:pair.original)
                var rest=target[...],hits=0
                for fragment in fragments {
                    if let match=rest.range(of:fragment) {
                        hits+=1
                        rest=rest[match.lowerBound...].dropFirst(6)
                    }
                }
                if hits>=3 && hits*2>=fragments.count {candidates.append((hits*6,pair))}
            }
        }
        candidates.sort{$0.0>$1.0}
        guard let (score,item)=candidates.first,
              candidates.count==1 || score>candidates[1].0*3/2 else {return nil}
        let rect=reverse ? item.source:item.target
        guard rect.count==4,rect.allSatisfy({(0...1).contains($0)}),rect[2]>rect[0],rect[3]>rect[1] else {return nil}
        return Citation(page:page,quote:reverse ? item.original:item.translated,
                        rect:[rect[0],rect[1],rect[2]-rect[0],rect[3]-rect[1]],start:-3,end:-3)
    }
}
